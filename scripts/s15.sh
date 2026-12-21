#!/usr/bin/env bash
# S15 (Opus): keyboard fine tuning. Stages:
#   bash ~/atarist-plan/scripts/s15.sh bench    sim/s15/tb_shlk.v (left SHIFT filter: PASS, control FAIL), tb_keys (S7), tb_kdelay (S12) and its control
# Prep, app, golden, commit, build and artifact are s12.sh's stages (bench there runs the S12 set; s14.sh bench the S14 set).
set -euo pipefail
PLAN=~/atarist-plan
fatal() { echo "FATAL: $*"; exit 1; }
stage_bench() {
  local out="$PLAN/s15_out/bench"; rm -rf "$out"; mkdir -p "$out"
  if ! command -v iverilog >/dev/null 2>&1; then
    [ -f ~/tools/oss-cad-suite/environment ] || fatal "no iverilog and no OSS CAD Suite"
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
  local c
  for c in 0 1; do
    iverilog -g2012 -P tb_shlk.CTL=$c -o "$out/sh$c" "$PLAN/sim/s15/tb_shlk.v" "$PLAN/rtl/st_keys.v" > "$out/shiv$c.log" 2>&1 || fatal "iverilog tb_shlk CTL=$c"
    vvp -n "$out/sh$c" > "$out/sh$c.log" 2>&1 || true
  done
  grep -q "CTL=0): .* 0 errors: PASS" "$out/sh0.log" || { tail -4 "$out/sh0.log"; fatal "tb_shlk does not pass"; }
  grep -q "FAIL" "$out/sh1.log" || fatal "tb_shlk control CTL=1 passed"
  echo "bench: tb_shlk: $(grep -o '[0-9]* checks, 0 errors: PASS' "$out/sh0.log"), control FAIL: OK"
  iverilog -g2012 -o "$out/tk" "$PLAN/sim/s7/tb_keys.v" "$PLAN/rtl/st_keys.v" "$PLAN/rtl/st_joy.v" > "$out/tkiv.log" 2>&1 || fatal "iverilog tb_keys"
  vvp -n "$out/tk" > "$out/tk.log" 2>&1 || true
  grep -q "S7 keys bench: .* PASS" "$out/tk.log" || { grep FAIL "$out/tk.log" | head -5; fatal "tb_keys does not pass"; }
  echo "bench: tb_keys: $(grep -o '[0-9]* checks, PASS' "$out/tk.log"): OK"
  bash "$PLAN/scripts/s12.sh" bench 2>&1 | grep -E "tb_kdelay|FATAL" | sed "s/^/s12: /"
}
case "${1:-}" in
  bench) mkdir -p "$PLAN/s15_out"; stage_bench;;
  *) echo "usage: s15.sh bench"; exit 2;;
esac
