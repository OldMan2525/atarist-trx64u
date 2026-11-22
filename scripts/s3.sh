#!/usr/bin/env bash
# S3 st_mem bench. Lives in the work repo; build output goes to ~/atarist-sim/s3_out (ignored by git).
#   bash ~/atarist-sim/scripts/s3.sh bench [n]      Verilator: st_mem + st_ce + DDR2 model vs a reference array, n accesses (default
#                                                    1,000,000) in three DDR2 / frame-writer-burst configurations, plus the negative
#                                                    control (hold off: the assertions must fire). ~1 min.
#   bash ~/atarist-sim/scripts/s3.sh bench_iv [n]   the same bench A on iverilog (default 200,000 accesses; 1M takes ~5 min)
# Needs the TRX tree (~/TRX64U-MultiCore) only for host/sim/mig_ui_model.v (the DDR2 UI model). OSS CAD Suite from S0.
set -euo pipefail

PLAN=~/atarist-sim
TRX=~/TRX64U-MultiCore
OUT=$PLAN/s3_out
SRC="$PLAN/sim/s3/tb_st_mem.v $PLAN/rtl/st_mem.v $PLAN/rtl/st_ce.v $TRX/host/sim/mig_ui_model.v"
VWARN="-Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-BLKSEQ"

oss_env() {
  [ -f ~/tools/oss-cad-suite/environment ] || { echo "FATAL: OSS CAD Suite missing (scripts/s0.sh setup)"; exit 1; }
  # shellcheck disable=SC1091
  source ~/tools/oss-cad-suite/environment
}
need_files() {
  local f
  for f in $SRC; do [ -f "$f" ] || { echo "FATAL: $f missing"; exit 1; }; done
}

stage_bench() {
  oss_env; need_files
  mkdir -p "$OUT"
  local n=${1:-1000000} cfg name args
  echo "bench: $(verilator --version | cut -d' ' -f1-2), $n accesses per configuration"
  for cfg in \
    "a|-GRD_LAT=8 -GSEED=1" \
    "b|-GRD_LAT=5 -GSTALL_PCT=0 -GBURST_P10K=0 -GSEED=2" \
    "c|-GRD_LAT=20 -GMISS_LAT=8 -GSTALL_PCT=10 -GBURST_P10K=80 -GBURST_MAX=64 -GSEED=3" \
    "n|-GRD_LAT=8 -GNOHOLD=1"; do
    name=${cfg%%|*}; args=${cfg#*|}
    local nn=$n; [ "$name" = n ] && nn=$(( n < 100000 ? n : 100000 ))
    rm -rf "$OUT/v_$name"
    # shellcheck disable=SC2086
    verilator --binary --timing $VWARN -O2 -GNACC=$nn $args --top-module tb_st_mem --Mdir "$OUT/v_$name" -o tb $SRC \
      > "$OUT/build_$name.log" 2>&1 || { echo "FATAL: build $name failed:"; grep -E '%Error' "$OUT/build_$name.log" | head; exit 1; }
    "$OUT/v_$name/tb" > "$OUT/run_$name.log" 2>&1 || true
    echo "== $name: $args"
    grep -E '^(S3 assert|S3 stall|S3 lag|PASS|FAIL|CONTROL)' "$OUT/run_$name.log" || { echo "FATAL: no result, see $OUT/run_$name.log"; exit 1; }
  done
}

stage_bench_iv() {
  oss_env; need_files
  mkdir -p "$OUT"
  local n=${1:-200000}
  iverilog -g2012 -o "$OUT/tb_iv" -P tb_st_mem.NACC="$n" $SRC
  vvp "$OUT/tb_iv" > "$OUT/run_iv.log" 2>&1 || true
  echo "== iverilog, $n accesses"
  grep -E '^(S3 assert|S3 stall|S3 lag|PASS|FAIL)' "$OUT/run_iv.log" || { echo "FATAL: no result, see $OUT/run_iv.log"; exit 1; }
}

case "${1:-}" in
  bench)    stage_bench "${2:-1000000}" ;;
  bench_iv) stage_bench_iv "${2:-200000}" ;;
  *) echo "usage: $0 bench [n] | bench_iv [n]"; exit 2 ;;
esac
