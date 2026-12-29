#!/usr/bin/env bash
# The Atari ST core on MultiCore v0.3.10 / SDK 0.9.0, in a build tree of its own (~/trx-atarist-0310; no other core's tree is touched).
#   bash scripts/v0310.sh all      tree, build, pack (45 to 90 minutes; one Vivado run at a time, it refuses to start beside another)
#   bash scripts/v0310.sh tree     v0.3.10 + cores/atarist made by tools/gen_tree.py, every file compared with the tree the benches ran on; one commit
#   bash scripts/v0310.sh build    build_core.sh (the bitstream; its own pack uses the shared app and may stop: ignored, `pack` makes the real .cor)
#   bash scripts/v0310.sh pack     the ST's app from the published SDK 0.9.0 + this build's bitstream -> ~/trx64-artifacts/atarist-<commit>.cor
#   bash scripts/v0310.sh bench    the S20 / S21 benches (verilator 5, iverilog, binutils-m68k-linux-gnu; optional, they ran in the workspace)
# Every step stops with "STOP:" and the reason. Safe to run again. Timing is thin (v0.3.8.1: WNS +0.027 ns): a failed build stops with its WNS and packs nothing.
# Env overrides: T (tree), UP / MUP (git URLs or paths of MultiCore, MegaST), MEGAST (a MegaST checkout), ART (output folder), BIT (bitstream).
set -euo pipefail
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-atarist-0310}; TAG=v0.3.10; BR=atarist-0.3.10
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}; MUP=${MUP:-git@github.com:freemchr/MegaST.git}; MC=6ad2928967a7c5349135927428ba2a7176c89cdd
SDK=trx64-sdk-0.9.0.tar.gz; SHA=9f5d1c6199bc913cee6baf3ccb0f3ca20aab9eefbb5f16f5b9890484e3b279b6
OUT=$W/v0310_out; ART=${ART:-$HOME/trx64-artifacts}; mkdir -p "$OUT"
stop() { echo "STOP: $*"; exit 1; }
g() { git -c user.name=OldMan2525 -c user.email=81668787+OldMan2525@users.noreply.github.com "$@"; }

tree() {
  [ -z "$(git -C "$W" status --short)" ] || stop "$W has uncommitted changes (git -C $W status --short)"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  local t; for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes (git -C $T status --short)"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR"; else git checkout -q -b "$BR" "$TAG"; fi
  [ "$(git merge-base HEAD "$TAG")" = "$(git rev-parse "$TAG^{commit}")" ] || stop "$BR is not based on $TAG"
  local M=${MEGAST:-$HOME/MegaST}
  git -C "$M" cat-file -e "$MC" 2>/dev/null || { M=$HOME/MegaST-pin; [ -d "$M/.git" ] || git clone -q "$MUP" "$M" || stop "clone of MegaST"; git -C "$M" cat-file -e "$MC" || stop "MegaST has no commit $MC"; }
  python3 -I "$W/tools/gen_tree.py" "$T" "$M" || stop "the tree is not the tested one"
  [ "$(git hash-object cores/atarist/mono/host/bootrom_pkg.vhd)" = 886c4cff075681ba3df1a55db1cf78de51772815 ] || stop "wrong boot ROM in mono/host"
  [ -z "$(git status --short --ignored cores/atarist | grep '^!!')" ] || stop ".gitignore hides a file of cores/atarist"
  python3 tools/toml_a_list.py check atarist || stop "toml_a_list.py check atarist"
  python3 tools/core_toml.py --check || stop "core_toml.py --check"
  git add -A cores/atarist
  [ -z "$(git status --porcelain | grep -v '^[AMDR]  ')" ] || stop "changes outside cores/atarist"
  git diff --cached --quiet || g commit -q -m "atarist: large core on MultiCore 0.3.10 (work repo $(git -C "$W" rev-parse --short HEAD))"
  echo "tree: OK $(git log --oneline -1)"
}
build() {
  cd "$T" || stop "no $T: run tree first"
  [ "$(git branch --show-current)" = "$BR" ] && [ -d cores/atarist ] && [ -z "$(git status --short)" ] || stop "$T is not clean on $BR: run tree first"
  local dps w; dps=$(docker ps --format '{{.Image}}') || stop "docker ps failed: cannot tell whether another Vivado run is on"
  ! grep -q vivado <<<"$dps" || stop "another Vivado run is on (docker ps): wait for it, then: bash $W/scripts/v0310.sh build, then pack"
  export PATH="$HOME/bin:$PATH"; command -v build_core.sh >/dev/null || stop "no build_core.sh in ~/bin"
  rm -f "$OUT/build.ok"; date +%s > "$OUT/build.start"
  echo "build: started $(date +%H:%M), log $OUT/build.log"
  TRX_REPO="$T" build_core.sh atarist > "$OUT/build.log" 2>&1 || true
  grep -nE 'mono cache|WNS|timing failed|no bitstream|=== impl' "$OUT/build.log" | tail -8 || true
  ! grep "cannot remove /srv/trx64-build/app-src" "$OUT/build.log" || stop "root-owned files: with no other build running, sudo rm -rf /srv/trx64-build/app-src, then build again"
  if grep -qi 'timing failed' "$OUT/build.log"; then
    w=$(grep -oE 'WNS (mono atarist: )?-?[0-9]+\.[0-9]+' "$OUT/build.log" | tail -1 | grep -oE -- '-?[0-9.]+$' || true)
    grep -A12 'timing failed for mono atarist' "$OUT/build.log" | cut -c1-200 | head -13 || true
    stop "TIMING FAILED, WNS ${w:-unknown} ns (must be 0 or more; v0.3.8.1 had +0.027). Nothing is packed. Do not change constraints: paste these lines back and keep $OUT/build.log"
  fi
  ! grep -q 'mono atarist: \(no bitstream\|stopped\)' "$OUT/build.log" || { tail -25 "$OUT/build.log"; stop "no bitstream was made"; }
  ! grep -q 'NOT the current key' "$OUT/build.log" || stop "build_core.sh took an older bitstream from its cache: keep $OUT/build.log"
  grep -qE 'mono cache hit|WNS' "$OUT/build.log" || { tail -25 "$OUT/build.log"; stop "no bitstream was made"; }
  # a file Vivado could not read or a dropped constraint gives only a warning, and a wrong core
  if grep -nE 'CRITICAL WARNING.*(Synth 8-4445|Synth 8-2898|Designutils 20-1307|could not open|cannot open)' "$OUT/build.log" | head -5 | grep .; then stop "Vivado skipped a file or a constraint"; fi
  local bit; bit=$(bitfile)
  [ -s "$bit" ] || stop "no bitstream at $bit"
  grep -q 'mono cache hit' "$OUT/build.log" || [ "$(stat -c %Y "$bit")" -ge "$(cat "$OUT/build.start")" ] || stop "$bit is older than this build"
  echo "$(git rev-parse HEAD) $(sha256sum < "$bit" | cut -d' ' -f1)" > "$OUT/build.ok"
  echo "build: OK"
}
bitfile() { echo "${BIT:-/srv/trx64-build/cache/multicore/runs/local/large-atarist/atarist_mono.bit}"; }
pack() {
  cd "$T" || stop "no $T"
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes"
  local bit C; bit=$(bitfile); C=$(git rev-parse --short=8 HEAD)
  [ -s "$OUT/build.ok" ] && [ -s "$bit" ] || stop "no finished build ($OUT/build.ok, $bit): run build first"
  [ "$(cat "$OUT/build.ok")" = "$(git rev-parse HEAD) $(sha256sum < "$bit" | cut -d' ' -f1)" ] || stop "the bitstream is not the one this script built from $C: run build again (unchanged gateware comes from the cache)"
  mkdir -p "$HOME/trx64-sdk" "$ART"; rm -rf "$OUT/app" "$OUT/cor"; mkdir -p "$OUT/app" "$OUT/cor"
  [ -s "$HOME/trx64-sdk/$SDK" ] || curl -fsSL -o "$HOME/trx64-sdk/$SDK" "https://github.com/trx64-mc/sdk-foundation/releases/download/sdk-0.9.0/$SDK" || stop "download of $SDK"
  echo "$SHA  $HOME/trx64-sdk/$SDK" | sha256sum -c --quiet || stop "the SDK file is not sdk-0.9.0's (delete $HOME/trx64-sdk/$SDK)"
  if command -v riscv32-unknown-elf-gcc >/dev/null; then bash tools/sdk_core_app.sh "$HOME/trx64-sdk/$SDK" atarist "$OUT/app" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }
  else docker run --rm --init --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$T:/w" -v "$HOME/trx64-sdk:/sdk:ro" -v "$OUT/app:/out" -w /w 1541u-build:latest \
    -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$SDK atarist /out" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }; fi
  grep 'sdk_core_app: ok' "$OUT/link.log" | cut -c1-80
  mget() { TRX_CORE_DESC="$T/cores/atarist/mono/core.toml" python3 tools/core_toml.py get atarist "$1"; }
  bash tools/pack_large_cor.sh --id atarist --name "$(mget name)" --short "$(mget short)" --version "$(mget version)" --bit "$bit" --app-bin "$OUT/app/atarist.app" --heap 0 \
    --sizes cores/atarist/app/sdk.toml --bit-commit "$C" --app-commit "$C" --out "$OUT/cor" > "$OUT/pack.log" 2>&1 || { tail -20 "$OUT/pack.log"; stop "the packer stopped"; }
  cp "$OUT/cor/atarist.cor" "$ART/atarist-$C.cor"; ls -l "$ART/atarist-$C.cor" | awk '{print $5, $9}'; sha256sum "$ART/atarist-$C.cor"
  echo "pack: OK"
}
bench() {
  local M=${MEGAST:-$HOME/MegaST} H=$T/cores/atarist/mono/host b=$OUT/bench; rm -rf "$b"; mkdir -p "$b"
  v() { local n=$1; shift; verilator --binary --timing -O3 --x-assign fast --no-assert -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 --Mdir "$b/$n" "$@" > "$b/$n.log" 2>&1 || { grep Error "$b/$n.log" | head -3; stop "verilator $n"; }; "$b/$n"/V* | grep -v finish | tail -1; }
  echo "page flip:";       v flip --top-module tb -DN=16 "$W/sim/s20/tb_flip.v" "$H/pix_layer.v"
  echo "HDMI and A/V:";    v dual --top-module tb -DSTD=2 -DBURST=60 "$W/sim/s20/tb_dual.v" "$H/pix_layer.v" "$H/av_rgb.v" "$T/cores/common/av_port.v"
  echo "mirror, busy:";    v vfb --top-module tb_vfb_busy "$W/sim/s20/tb_vfb_busy.v" "$W"/rtl/st_{vfb,afifo_rr,ce}.v
  echo "MIDI OUT:";        v midi --top-module tb_midi_out -DFAW=4 "$W/sim/s20/tb_midi_out.v" "$W"/rtl/st_{midi_rx,afifo_rr,ce}.v "$M/CORE/AtariST_MiSTer/rtl/acia.v"
  g++ -DUSB_MIDI_NATIVE_TEST -I "$W/upstream/app/lib" -o "$b/tmo" "$W/sim/s20/test_usb_midi_out.cc" "$W/upstream/app/lib/usb_midi.cc" && "$b/tmo"
  echo "MIDI IN, load:";   v link --top-module tb_link "$W/sim/s21/tb_link.v" "$W/sim/s21/old_midi.v" "$W"/rtl/st_{midi,ce,ikbd_ce}.v "$M/CORE/AtariST_MiSTer/rtl/acia.v"
  echo "keyboard, load:";  ARGS="+ms=400 +lat=45" bash "$W/sim/s21/sys/run.sh" "$M" "$b/kbd" 2>&1 | grep 'S21' | tail -1
  echo "whole core:";      bash "$W/sim/s20/sys/run.sh" "$M" "$b/sys" 2>&1 | grep 'S20' | tail -1
}
case "${1:-}" in tree|build|pack|bench) "$1" ;; all) tree; build; pack ;; *) sed -n '2,10p' "$0"; exit 2 ;; esac
