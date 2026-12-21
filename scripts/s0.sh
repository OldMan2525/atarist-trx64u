#!/usr/bin/env bash
# S0 baseline sim for the Atari ST (MegaST) port. Lives outside every repo.
#   bash ~/atarist-plan/scripts/s0.sh setup    OSS CAD Suite, EmuTOS 192k (pinned), build MegaST's sim
#   bash ~/atarist-plan/scripts/s0.sh run [n]  n-frame sim (default 300) -> ~/atarist-plan/s0_out (long: run in tmux)
#   bash ~/atarist-plan/scripts/s0.sh repeat   60-frame second run, hashes compared with the first run
#   bash ~/atarist-plan/scripts/s0.sh sheet    contact sheet of the written frames (every 10th) to find the desktop
# Idempotent: every stage skips what is already done.
set -euo pipefail

PLAN=~/atarist-plan
TOOLS=~/tools
ROMS=~/atarist-roms          # ROM images: never inside a repo
SIM=~/MegaST/CORE/sim
OUT=$PLAN/s0_out
OUT2=$PLAN/s0_out_repeat

EMUTOS_VER=1.4
EMUTOS_ZIP=emutos-192k-$EMUTOS_VER.zip
EMUTOS_URL=https://downloads.sourceforge.net/project/emutos/emutos/$EMUTOS_VER/$EMUTOS_ZIP
EMUTOS_SHA256=59abac06a2d29b0864c5a7cfb2af65f022c337aed34188e174a9a08cc737e4bc  # pinned 21 Nov 2026 (first download)
EMUTOS_IMG=etos192uk.img     # UK = PAL 50 Hz

mkdir -p "$PLAN" "$TOOLS" "$ROMS"

oss_env() {
  [ -f "$TOOLS/oss-cad-suite/environment" ] || { echo "FATAL: OSS CAD Suite missing, run setup"; exit 1; }
  # shellcheck disable=SC1091
  source "$TOOLS/oss-cad-suite/environment"
}

find_simst() {
  [ -x "$SIM/obj_dir/simst" ] && echo "$SIM/obj_dir/simst" || true
}

hash_frames() {   # $1 = dir -> $1.sha256 (file names relative, sorted)
  ( cd "$1" && find . -type f | sort | xargs -r sha256sum ) > "$1.sha256"
}

stage_tools() {
  if [ -x "$TOOLS/oss-cad-suite/bin/verilator" ]; then
    echo "tools: OSS CAD Suite already installed ($(cat "$TOOLS/oss-cad-suite.tag" 2>/dev/null || echo '?'))"
  else
    local api url name
    api=$(curl -fsSL https://api.github.com/repos/YosysHQ/oss-cad-suite-build/releases/latest)
    url=$(printf '%s' "$api" | python3 -c 'import json,sys; a=json.load(sys.stdin)["assets"]; print(next(x["browser_download_url"] for x in a if "linux-x64" in x["name"] and x["name"].endswith(".tgz")))')
    name=${url##*/}
    echo "tools: downloading $name"
    curl -fL --retry 3 -o "$TOOLS/$name" "$url"
    tar xzf "$TOOLS/$name" -C "$TOOLS"
    sha256sum "$TOOLS/$name" > "$TOOLS/oss-cad-suite.tag"
    rm -f "$TOOLS/$name"
  fi
  oss_env
  echo "tools: $(verilator --version)"
  echo "tools: $(ghdl --version | head -1)"
}

stage_tos() {
  if [ ! -f "$ROMS/$EMUTOS_ZIP" ]; then
    curl -fL --retry 3 -o "$ROMS/$EMUTOS_ZIP" "$EMUTOS_URL"
  fi
  local got
  got=$(sha256sum "$ROMS/$EMUTOS_ZIP" | cut -d' ' -f1)
  if [ -z "$EMUTOS_SHA256" ]; then
    echo "tos: NOT PINNED YET. Paste this line back: EMUTOS_SHA256=$got"
  elif [ "$got" != "$EMUTOS_SHA256" ]; then
    echo "FATAL: $EMUTOS_ZIP sha256 $got, expected $EMUTOS_SHA256"; exit 1
  else
    echo "tos: $EMUTOS_ZIP sha256 OK"
  fi
  if [ ! -f "$ROMS/$EMUTOS_IMG" ]; then
    python3 -I - "$ROMS/$EMUTOS_ZIP" "$EMUTOS_IMG" "$ROMS" <<'PY'
import sys, zipfile, os
z = zipfile.ZipFile(sys.argv[1])
m = [n for n in z.namelist() if os.path.basename(n) == sys.argv[2]]
if not m: sys.exit("FATAL: %s not in zip; images: %s" % (sys.argv[2], [n for n in z.namelist() if n.endswith(".img")]))
open(os.path.join(sys.argv[3], sys.argv[2]), "wb").write(z.read(m[0]))
PY
  fi
  echo "tos: $(ls -l "$ROMS/$EMUTOS_IMG" | awk '{print $5, $9}')"
  sha256sum "$ROMS/$EMUTOS_IMG"
}

stage_build() {
  oss_env
  echo "build: MegaST at $(git -C ~/MegaST rev-parse HEAD 2>/dev/null || echo 'not a git checkout')"
  echo "--- sim dir"
  ls "$SIM" | head -30
  echo "--- build.sh (first 40 lines)"
  sed -n 1,40p "$SIM/build.sh"
  echo "--- build"
  # Verilator 5.05x makes USEBEFOREDECL (a parameter used above its declaration, legal in
  # older tools and in Vivado) an error; MegaST's RTL does this in gstmcu/ and fdc1772/.
  # Waive it here instead of touching upstream files.
  echo "build: VFLAGS=${VFLAGS:-} -Wno-USEBEFOREDECL"
  ( cd "$SIM" && VFLAGS="${VFLAGS:-} -Wno-USEBEFOREDECL" bash ./build.sh ) > "$PLAN/s0_build.log" 2>&1 || {
    echo "FATAL: build failed, errors in $PLAN/s0_build.log:"
    grep -E '%Error' "$PLAN/s0_build.log" | head -20 || true
    grep -vE '%Warning|^ +[:|0-9]|^ +\^' "$PLAN/s0_build.log" | tail -15 || true; exit 1; }
  grep -oE '%Warning-[A-Z0-9]+' "$PLAN/s0_build.log" | sort | uniq -c || true
  local s; s=$(find_simst)
  [ -n "$s" ] || { echo "FATAL: build ran but no simst binary found under $SIM"; tail -15 "$PLAN/s0_build.log"; exit 1; }
  echo "build: OK, $s"
}

run_sim() {   # $1 = frames, $2 = out dir
  oss_env
  local s; s=$(find_simst)
  [ -n "$s" ] || { echo "FATAL: no simst, run setup"; exit 1; }
  rm -rf "$2"; mkdir -p "$2"
  echo "run: simst $ROMS/$EMUTOS_IMG $1 $2/f   (started $(date +%T); every 10th frame -> $2/f_NNN.ppm)"
  ( cd "$SIM/obj_dir" && time ./simst "$ROMS/$EMUTOS_IMG" "$1" "$2/f" ) > "$2.log" 2>&1 || {
    echo "FATAL: sim failed, last lines of $2.log:"; tail -25 "$2.log"; exit 1; }
  hash_frames "$2"
  echo "run: done $(date +%T), $(wc -l < "$2.sha256") files in $2"
  tail -4 "$2.log"
  find "$2" -type f | sort | sed -n '1p;$p'
}

stage_repeat() {
  [ -f "$OUT.sha256" ] || { echo "FATAL: run the long sim first"; exit 1; }
  run_sim 60 "$OUT2"
  # compare by file name: the 60-frame run must match the first 60 frames of the 300-frame run
  local diffs
  diffs=$(join -1 2 -2 2 <(sort -k2 "$OUT2.sha256") <(sort -k2 "$OUT.sha256") | awk '$2 != $3 {print $1}' || true)
  echo "repeat: $(wc -l < "$OUT2.sha256") files compared"
  if [ -z "$diffs" ]; then echo "repeat: DETERMINISTIC"
  else echo "repeat: NOT DETERMINISTIC, $(echo "$diffs" | wc -l) differ, first: $(echo "$diffs" | head -3 | tr '\n' ' ')"; fi
}

stage_sheet() {
  command -v montage >/dev/null || { echo "sheet: installing ImageMagick"; sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y imagemagick >/dev/null; }
  local files; files=$(find "$OUT" -type f -name '*.ppm' | sort)
  [ -n "$files" ] || { echo "FATAL: no .ppm frames in $OUT"; find "$OUT" -type f | head -5; exit 1; }
  # shellcheck disable=SC2086
  montage -label '%t' -pointsize 10 $files -tile 6x -geometry 320x200+2+2 "$PLAN/s0_sheet.png"
  echo "sheet: $PLAN/s0_sheet.png"
}

case "${1:-}" in
  setup)  stage_tools; stage_tos; stage_build ;;
  run)    run_sim "${2:-300}" "$OUT" ;;
  repeat) stage_repeat ;;
  sheet)  stage_sheet ;;
  *) echo "usage: $0 setup|run|repeat|sheet"; exit 2 ;;
esac
