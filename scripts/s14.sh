#!/usr/bin/env bash
# S14 (Opus): the Viking / SM194 card, 1280 x 1024 mono. Stages:
#   bash ~/atarist-sim/scripts/s14.sh info     the lines of MegaST's atarist_m65.sv the S14 patch needs (viking_en, the card's memory path), as patched for the build
#   bash ~/atarist-sim/scripts/s14.sh bench    sim/s14/tb_vfb.v (st_vfb: fix PASS, control FAIL), the S3 st_mem bench (Viking RAM region), s12.sh bench
#   bash ~/atarist-sim/scripts/s14.sh host     tools/s14_host.py on the TRX tree: Video::select_picture shows a frame-buffer alternative from its own buffer
# Prep, app, golden, commit, build and artifact are s12.sh's stages.
set -euo pipefail
PLAN=~/atarist-sim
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

stage_host() {
  python3 -I "$PLAN/tools/s14_host.py" "$TRX"
  git -C "$TRX" diff --stat -- coreapp/src/video.h coreapp/src/video.cc | tail -1
}

case "${1:-}" in
  info) stage_info;;
  bench) mkdir -p "$PLAN/s14_out"; stage_bench;;
  host) stage_host;;
  *) echo "usage: s14.sh info|bench|host"; exit 2;;
esac
