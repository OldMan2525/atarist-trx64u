#!/usr/bin/env bash
# S17: two ACSI hard disks. bash ~/atarist-plan/scripts/s17.sh bench   (st_hdd + st_bmux bench, iverilog; then s18.sh prep/commit/build/pack)
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
OUT="$PLAN/s17_out"; mkdir -p "$OUT"
fatal() { echo "FATAL: $*"; exit 1; }
case "${1:-}" in
bench)
  iverilog -g2012 -o "$OUT/th" "$PLAN/sim/s17/tb_hdd.v" "$PLAN/rtl/st_hdd.v" "$PLAN/rtl/st_bmux.v" || fatal iverilog
  vvp -n "$OUT/th" | grep -E "^(S17|FAIL)" | tee "$OUT/bench.log" | tail -4
  grep -q "| PASS" "$OUT/bench.log" || fatal "st_hdd bench" ;;
*) fatal "stage: bench" ;;
esac
