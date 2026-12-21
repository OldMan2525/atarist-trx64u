#!/usr/bin/env bash
# S5 clock check. Lives in the work repo; build output goes to ~/atarist-plan/s5_out (ignored by git).
#   bash ~/atarist-plan/scripts/s5.sh bench     iverilog (pure RTL, no ROMs, no TRX tree): st_ce + BUFGCE model and st_ikbd_ce measured over
#                                               a 20 ms window on the bench's own time axis, in all 4 vmodes, for two candidate base clocks
#                                               (34.000 MHz own MMCM, 34.483 MHz = 1000/29 from mmcm_ddr CLKOUT3), without and with stall
#                                               bursts (~2 % of the time held), plus a negative control (FTWs 200 ppm off must FAIL).
#                                               16 runs + control, 8 in parallel, about 1-2 min.
# Passes when every run prints PASS (error of the gated ST clock and of the IKBD clock < 0.01 %, BUFGCE edges = ce samples = st_edges,
# ce pulses = clk2 rising edges, no lost ticks) and the control prints FAIL.
set -euo pipefail

PLAN=~/atarist-plan
OUT=$PLAN/s5_out
SRC="$PLAN/sim/s5/tb_clk.v $PLAN/rtl/st_ce.v $PLAN/rtl/st_ikbd_ce.v"

oss_env() {
  if ! command -v iverilog >/dev/null 2>&1; then
    [ -f ~/tools/oss-cad-suite/environment ] || { echo "FATAL: no iverilog and no OSS CAD Suite (scripts/s0.sh setup)"; exit 1; }
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
}

one() {   # one <tag> <FB_HZ> <VMODE> <HOLD_START> [FTW_ERR_PPM]
  local tag=$1 fb=$2 vm=$3 hs=$4 ppm=${5:-0}
  # shellcheck disable=SC2086
  iverilog -g2012 -o "$OUT/t_$tag" -Ptb_clk.FB_HZ="$fb" -Ptb_clk.VMODE="$vm" -Ptb_clk.HOLD_START="$hs" -Ptb_clk.FTW_ERR_PPM="$ppm" $SRC
  vvp "$OUT/t_$tag" > "$OUT/r_$tag.log" 2>&1 || true
}

stage_bench() {
  oss_env
  rm -rf "$OUT"; mkdir -p "$OUT"
  local n=0
  for fb in 34000000 34482759; do
    for vm in 0 1 2 3; do
      for hs in 0 64; do
        one "${fb}_v${vm}_h${hs}" "$fb" "$vm" "$hs" &
        n=$((n+1)); [ $((n % 8)) -eq 0 ] && wait
      done
    done
  done
  one "control" 34000000 0 0 200 &
  wait
  echo "--- the 16 runs (base, vmode, without / with stall bursts)"
  for fb in 34000000 34482759; do for vm in 0 1 2 3; do for hs in 0 64; do
    grep -h '^S5 vmode' "$OUT/r_${fb}_v${vm}_h${hs}.log"
  done; done; done
  echo "--- details of two runs (34 MHz, vmode 0, without / with bursts)"
  grep -h '^S5   ' "$OUT/r_34000000_v0_h0.log" "$OUT/r_34000000_v0_h64.log" || true
  local pass fail
  pass=$(cat "$OUT"/r_*_v*_h*.log | grep -c '^S5 vmode.*| PASS$' || true)
  fail=$(cat "$OUT"/r_*_v*_h*.log | grep -c '^S5 vmode.*| FAIL$' || true)
  if [ "$pass" -eq 16 ] && [ "$fail" -eq 0 ]; then echo "check 1: gated ST clock and IKBD clock error < 0.01 % in 4 vmodes x 2 bases x 2 loads: 16 PASS: OK"
  else echo "FATAL: check 1: $pass PASS, $fail FAIL of 16"; exit 1; fi
  if grep -q '^S5 vmode.*| FAIL$' "$OUT/r_control.log"; then echo "check 1 control: FTWs 200 ppm off are caught (FAIL as it must): OK"
  else echo "FATAL: control did not fail"; exit 1; fi
  echo "S5 clock bench: PASS"
}

case "${1:-}" in
  bench) stage_bench ;;
  *) echo "usage: s5.sh bench"; exit 1 ;;
esac
