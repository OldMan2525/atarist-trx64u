#!/usr/bin/env bash
# S14 (Opus): the Viking / SM194 card, 1280 x 1024 mono. Stages:
#   bash ~/atarist-plan/scripts/s14.sh info     the lines of MegaST's atarist_m65.sv the S14 patch needs (viking_en, the card's memory path), as patched for the build
#   bash ~/atarist-plan/scripts/s14.sh bench    sim/s14/tb_vfb.v (st_vfb: fix PASS, control FAIL), the S3 st_mem bench (Viking RAM region), s12.sh bench
#   bash ~/atarist-plan/scripts/s14.sh mkpatch  writes s14_out/megast-s14.patch from the build copy (st_src): viking_en with BRAM_MEM = 2, the card's own
#                                                picture reads kept off the RAM port; prints it (paste it back: it goes to patches/ in the work repo)
#   bash ~/atarist-plan/scripts/s14.sh host     tools/s14_host.py on the TRX tree: Video::select_picture shows a frame-buffer alternative from its own buffer
# Prep, app, golden, commit, build and artifact are s12.sh's stages.
set -euo pipefail
PLAN=~/atarist-plan
TRX=~/TRX64U-MultiCore
fatal() { echo "FATAL: $*"; exit 1; }

stage_info() {
  local f; f=$(find "$TRX" -path "*st_src*" -name atarist_m65.sv 2>/dev/null | head -1 || true)
  [ -n "$f" ] || f=$(find "$TRX/cores/atarist" -name atarist_m65.sv 2>/dev/null | head -1 || true)
  [ -n "$f" ] || fatal "no atarist_m65.sv in $TRX (run a build or s12.sh prep first)"
  echo "info: $f"
  grep -n "BRAM_MEM" "$f" | head -20
  echo "--- viking_en"
  grep -n -B3 -A3 "wire *viking_en " "$f"
  echo "--- the card's memory path"
  grep -n -i "viking_read\|viking_vaddr\|viking_cycle\|viking_data\|dout64\|viking_hdmi\|vid_viking <=" "$f" | head -20
}

stage_bench() {
  local out="$PLAN/s14_out/bench"; rm -rf "$out"; mkdir -p "$out"
  if ! command -v iverilog >/dev/null 2>&1; then
    [ -f ~/tools/oss-cad-suite/environment ] || fatal "no iverilog and no OSS CAD Suite"
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
  local c
  for c in 0 1; do
    iverilog -g2012 -P tb_vfb.CTL=$c -o "$out/vfb$c" "$PLAN/sim/s14/tb_vfb.v" "$PLAN/rtl/st_vfb.v" "$PLAN/rtl/st_afifo_rr.v" > "$out/iv$c.log" 2>&1 \
      || { grep -v timescale "$out/iv$c.log" | head; fatal "iverilog tb_vfb CTL=$c"; }
    vvp -n "$out/vfb$c" > "$out/vfb$c.log" 2>&1 || true
  done
  grep -E "S14 vfb bench" "$out/vfb0.log" "$out/vfb1.log" | sed "s|$out/||"
  grep -q "CTL=0).* 0 errors: PASS" "$out/vfb0.log" || fatal "tb_vfb does not pass"
  grep -q "FAIL" "$out/vfb1.log" || fatal "tb_vfb control CTL=1 passed"
  echo "bench: tb_vfb: fix PASS, control FAIL: OK"
  bash "$PLAN/scripts/s3.sh" bench_iv 2>&1 | tail -2 | sed "s/^/s3: /"
  bash "$PLAN/scripts/s12.sh" bench 2>&1 | grep -E "bench:|FATAL" | sed "s/^/s12: /"
}

stage_mkpatch() {
  local f; f=$(find "$TRX" -path "*st_src*" -name atarist_m65.sv 2>/dev/null | head -1 || true)
  [ -n "$f" ] || fatal "no st_src/verilog/atarist_m65.sv in $TRX"
  local t="$PLAN/s14_out/mk"; rm -rf "$t"; mkdir -p "$t/orig/CORE/verilog" "$t/new/CORE/verilog"
  cp "$f" "$t/orig/CORE/verilog/atarist_m65.sv"
  python3 -I - "$t/orig/CORE/verilog/atarist_m65.sv" "$t/new/CORE/verilog/atarist_m65.sv" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = "wire       viking_en     = cfg_viking && !BRAM_MEM;    // the Viking card needs the SDRAM"
b = ("// TRX64U (BRAM_MEM = 2, S14): the card's RAM is on the external port (st_mem region 3) and its picture is made from the writes (st_vfb)\n"
     "wire       viking_en     = cfg_viking && (BRAM_MEM != 1);    // the Viking card needs the SDRAM or the external port")
r = "(viking_cycle & viking_active & viking_read)"
if s.count(a) != 1 or s.count(r) != 2:
    sys.exit("FATAL: mkpatch: anchors: viking_en %d (want 1), viking reads %d (want 2)" % (s.count(a), s.count(r)))
s = s.replace(a, b).replace(r, "(viking_cycle & viking_active & viking_read & (BRAM_MEM != 2))")
open(sys.argv[2], "w").write(s)
PY
  (cd "$t" && diff -ruN orig new > "$PLAN/s14_out/megast-s14.patch") || true
  [ -s "$PLAN/s14_out/megast-s14.patch" ] || fatal "empty patch"
  echo "mkpatch: $PLAN/s14_out/megast-s14.patch ($(grep -c '^@@' "$PLAN/s14_out/megast-s14.patch") hunks)"
  cat "$PLAN/s14_out/megast-s14.patch"
}

stage_cmppatch() {                                  # the committed patch against the one the VM made (headers aside): whitespace lost in the paste?
  local a="$PLAN/s14_out/megast-s14.patch" b="$PLAN/patches/megast-s14.patch"
  [ -f "$a" ] && [ -f "$b" ] || fatal "need both $a and $b"
  if diff <(grep -v '^[-+]\{3\} ' "$a") <(grep -v '^[-+]\{3\} ' "$b") >/dev/null; then echo "cmppatch: identical: OK"
  else diff <(grep -v '^[-+]\{3\} ' "$a") <(grep -v '^[-+]\{3\} ' "$b") | head -6; echo "cmppatch: DIFFERENT: cp $a $b"; fi
  local f; f=$(find "$TRX" -path "*st_src*" -name atarist_m65.sv 2>/dev/null | head -1 || true)
  grep -n "viking_enable" "$f" | grep -n "ram_a" | head -3 | sed 's/^/ram_en: /'
}

stage_host() {
  python3 -I "$PLAN/tools/s14_host.py" "$TRX"
  git -C "$TRX" diff --stat -- coreapp/src/video.h coreapp/src/video.cc | tail -1
}

case "${1:-}" in
  info) stage_info;;
  bench) mkdir -p "$PLAN/s14_out"; stage_bench;;
  host) stage_host;;
  mkpatch) mkdir -p "$PLAN/s14_out"; stage_mkpatch;;
  cmppatch) stage_cmppatch;;
  *) echo "usage: s14.sh info|bench|mkpatch|cmppatch|host"; exit 2;;
esac
