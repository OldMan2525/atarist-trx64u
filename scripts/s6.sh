#!/usr/bin/env bash
# S6 frame writer check. Lives in the work repo; build output goes to ~/atarist-plan/s6_out (ignored by git).
#   bash ~/atarist-plan/scripts/s6.sh bench     iverilog (pure RTL, no ROM, no TRX tree, no ST sim): rtl/st_pixw.v + rtl/st_font5x7.v against
#                                               sim/s6/tb_st_pixw.v, 11 runs in parallel (about 5-8 min with 4+ cores, each run 1-3 min):
#                                                 colour, mono                        : synthetic raster, random e_rdy (50 %), randomly gated clock
#                                                 colour short, mono short            : lines that end inside the window (padded), both blanking styles
#                                                 colour / mono with overlay          : OVERLAY=1, the strip is compared and printed
#                                                 colour x0=208                        : the window touches the right edge of the raster
#                                                 switch (overlay on)                  : the monitor changes at run time, frames 0,1 colour / 2,3 mono / 4,5 colour (mono flag,
#                                                                                        line doubling, window and ce rate change at a frame start, the ring goes on)
#                                                 colour starve, mono starve          : e_rdy dead for 80 us of every 533 us in frames 1-2
#                                                 control                             : reference shifted by one column, must FAIL
#   bash ~/atarist-plan/scripts/s6.sh lint      the same sources through verilator --lint-only (OVERLAY 0 and 1), if verilator is there
# Each run compares the whole 640 x 400 buffer of every frame with a reference computed from the raster formula (5 frames = the ring of four
# buffers wraps once) and counts the 32,000 words a frame must write. Passes when every run prints PASS and the control prints FAIL.
set -euo pipefail

PLAN=~/atarist-plan
OUT=$PLAN/s6_out
SIM=$PLAN/sim/s6/tb_st_pixw.v
RTL="$PLAN/rtl/st_pixw.v $PLAN/rtl/st_font5x7.v"

oss_env() {
  if ! command -v iverilog >/dev/null 2>&1 || ! command -v verilator >/dev/null 2>&1; then
    if [ -f ~/tools/oss-cad-suite/environment ]; then
      # shellcheck disable=SC1091
      source ~/tools/oss-cad-suite/environment
    else
      command -v iverilog >/dev/null 2>&1 || { echo "FATAL: no iverilog and no OSS CAD Suite (scripts/s0.sh setup)"; exit 1; }
    fi
  fi
}

stage_lint() {
  oss_env
  command -v verilator >/dev/null 2>&1 || { echo "FATAL: no verilator"; exit 1; }
  for o in 0 1; do
    # shellcheck disable=SC2086
    verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTH -Wno-PROCASSINIT -GOVERLAY=$o $RTL --top-module st_pixw
  done
  echo "lint OVERLAY 0 and 1: clean"
}

stage_bench() {
  oss_env
  rm -rf "$OUT"; mkdir -p "$OUT"
  # shellcheck disable=SC2086
  iverilog -g2012 -Wall -Ptb_st_pixw.OVL=0 -o "$OUT/tb0" $SIM $RTL
  # shellcheck disable=SC2086
  iverilog -g2012 -Wall -Ptb_st_pixw.OVL=1 -o "$OUT/tb1" $SIM $RTL
  local jobs=0 max
  max=$(nproc 2>/dev/null || echo 2)
  run() {   # run <tag> <build> <plusargs...>
    local tag=$1 b=$2; shift 2
    ( vvp "$OUT/$b" "$@" > "$OUT/r_$tag.log" 2>&1 || true ) &
    jobs=$((jobs+1)); if [ "$jobs" -ge "$max" ]; then wait -n || true; jobs=$((jobs-1)); fi
  }
  run starve_m  tb0 +mode=1 +frames=7 +starve=1 +rdy=40 +seed=5
  run starve_c  tb0 +mode=0 +frames=7 +starve=1 +rdy=40 +seed=6
  run colour    tb0 +mode=0 +frames=5 +rdy=50 +seed=1
  run mono      tb0 +mode=1 +frames=5 +rdy=50 +seed=2
  run short_c   tb0 +mode=0 +frames=5 +short=1 +rdy=20 +vs=0 +seed=3
  run short_m   tb0 +mode=1 +frames=5 +short=1 +rdy=25 +vs=1 +seed=4
  run ovl_c     tb1 +mode=0 +frames=5 +rdy=60 +seed=7
  run ovl_m     tb1 +mode=1 +frames=5 +rdy=60 +seed=8
  run edge_c    tb0 +mode=0 +frames=5 +x0=208 +y0=0 +rdy=100 +gate=80 +seed=9
  run switch    tb1 +switch=1 +frames=6 +rdy=50 +seed=11
  run control   tb0 +mode=1 +frames=2 +ctrl=1
  wait
  echo "--- the runs"
  local t pass=0 fail=0
  for t in colour mono short_c short_m ovl_c ovl_m edge_c switch starve_c starve_m; do
    grep -h '^S6 ' "$OUT/r_$t.log" | cut -c1-330 || echo "FATAL: no result line in r_$t.log"
    if grep -q '^S6 .*| PASS$' "$OUT/r_$t.log"; then pass=$((pass+1)); else fail=$((fail+1)); grep -E 'mismatch|FAIL|TIMEOUT' "$OUT/r_$t.log" | head -5 || true; fi
  done
  echo "--- overlay strip of the last frame (colour), buffer on top, reference below (the reference is the same picture)"
  grep -E '^  (overlay strip|[#.]{40})' "$OUT/r_ovl_c.log" | head -9 | cut -c1-170
  if [ "$pass" -eq 10 ] && [ "$fail" -eq 0 ]; then
    echo "check 1: colour, mono, short lines, overlay, window at the edge, colour<->mono switch, starved e_ port: 10 PASS (whole buffer compared every frame, 32,000 words a frame): OK"
  else echo "FATAL: check 1: $pass PASS, $fail FAIL of 10"; exit 1; fi
  if grep -q '^S6 .*| FAIL$' "$OUT/r_control.log"; then echo "check 1 control: a reference shifted by one column is caught (FAIL as it must): OK"
  else echo "FATAL: control did not fail"; exit 1; fi
  echo "S6 frame writer bench: PASS"
}

case "${1:-}" in
  bench) stage_bench ;;
  lint) stage_lint ;;
  *) echo "usage: s6.sh bench|lint"; exit 1 ;;
esac
