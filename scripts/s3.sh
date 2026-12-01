#!/usr/bin/env bash
# S3 st_mem bench. Lives in the work repo; build output goes to ~/atarist-sim/s3_out (ignored by git).
#   bash ~/atarist-sim/scripts/s3.sh bench [n]      Verilator: st_mem + st_ce + DDR2 model vs a reference array, n accesses (default
#                                                    1,000,000) in three DDR2 / frame-writer-burst configurations, plus the negative
#                                                    control (hold off: the assertions must fire). ~1 min.
#   bash ~/atarist-sim/scripts/s3.sh bench_iv [n]   the same bench A on iverilog (default 200,000 accesses; 1M takes ~5 min)
#   bash ~/atarist-sim/scripts/s3.sh build         check 2: copy the S2 work tree to ~/atarist-work/megast-s3, apply patches/megast-s3.patch, add
#                                                   rtl/st_mem.v, rtl/st_ce.v, sim/s3/st_rt.v (+ _eng.h), build simst with the real st_mem
#                                                   (second Verilated model Vst_rt) next to the S2 model, which stays as the lockstep shadow
#   bash ~/atarist-sim/scripts/s3.sh run [n]       ST_RT=1 simst on EmuTOS, n frames (default 380, ~45 min), then compare
#   bash ~/atarist-sim/scripts/s3.sh smoke         12 frames (~2 min): the S3 lines only, to see that it runs; S3_BREAK=<edge> is the control
#   bash ~/atarist-sim/scripts/s3.sh compare       only the comparison with S0 and S2 run a
# Needs the TRX tree (~/TRX64U-MultiCore) only for host/sim/mig_ui_model.v (the DDR2 UI model). OSS CAD Suite from S0.
set -euo pipefail

PLAN=~/atarist-sim
REF=$(cd "$(dirname "${BASH_SOURCE[0]}")/../sim/reference" && pwd)   # committed reference hashes
TRX=~/TRX64U-MultiCore
OUT=$PLAN/s3_out
TOS=~/atarist-roms/etos192uk.img
W2=~/atarist-work/megast-s2
W=~/atarist-work/megast-s3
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

stage_build() {
  oss_env; need_files
  [ -d "$W2/sim" ] || { echo "FATAL: $W2 missing (scripts/s2.sh build)"; exit 1; }
  rm -rf "$W"; cp -a "$W2" "$W"; rm -rf "$W/sim/obj_dir" "$W/sim/obj_rt" "$W/sim/rtl_sim"
  ( cd "$W" && patch -p2 --forward --quiet < "$PLAN/patches/megast-s3.patch" )
  cp "$PLAN/rtl/st_mem.v" "$PLAN/rtl/st_ce.v" "$PLAN/sim/s3/st_rt.v" "$PLAN/sim/s3/st_rt_eng.h" "$W/sim/"
  mkdir -p "$OUT"
  ( cd "$W/sim" && ST_RT="$W/sim" MIG="$TRX/host/sim/mig_ui_model.v" VFLAGS="-Wno-USEBEFOREDECL -DEXT_MEM" bash ./build.sh ) > "$OUT/sim_build.log" 2>&1 || {
    echo "FATAL: build failed:"; grep -E '%Error' "$OUT/sim_build.log" | head -20 || true; tail -5 "$OUT/sim_build.log"; exit 1; }
  [ -x "$W/sim/obj_dir/simst" ] || { echo "FATAL: no simst"; exit 1; }
  echo "build: OK (simst with the real st_mem)"
}

hash_frames() { ( cd "$1" && find . -type f | sort | xargs -r sha256sum ) > "$1.sha256"; }
cmp_runs() {
  local res
  res=$(join -1 2 -2 2 <(sort -k2 "$2") <(sort -k2 "$3") | awk '{n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first " f : ""}')
  echo "$1: $res"
}

stage_run() {   # $1 frames, $2 output name
  oss_env
  [ -x "$W/sim/obj_dir/simst" ] || { echo "FATAL: run build first"; exit 1; }
  [ -f "$TOS" ] || { echo "FATAL: $TOS missing"; exit 1; }
  local out=$OUT/$2
  rm -rf "$out"; mkdir -p "$out"
  echo "run: $1 frames, started $(date +%T)"
  ( cd "$W/sim/obj_dir" && ST_RT=1 ./simst "$TOS" "$1" "$out/f" ) > "$out.log" 2>&1 || { echo "run: FAILED, see $out.log"; tail -5 "$out.log"; exit 1; }
  echo "run: done $(date +%T)"
  grep -E '^S3 ' "$out.log" || { echo "FATAL: no S3 lines, see $out.log"; exit 1; }
  hash_frames "$out"
}

stage_compare() {
  local d f
  [ -f "$OUT/run.sha256" ] || { echo "FATAL: no run yet"; exit 1; }
  grep -E '^S3 ' "$OUT/run.log"
  cmp_runs "S3 vs S0  (st_mem = upstream)   " "$REF/s0_out.sha256" "$OUT/run.sha256"
  [ -f "$REF/s2_a.sha256" ] && cmp_runs "S3 vs S2 run a                    " "$REF/s2_a.sha256" "$OUT/run.sha256"
  d=$(grep -E '\./f_379\.ppm$' "$OUT/run.sha256" | cut -c1-16 || true)
  echo "f_379 S3: ${d:-missing}  (S0 desktop 6ffe4839a5d0bf1f)"
  f=$(grep -c 'MISMATCH' "$OUT/run.log" || true)
  echo "lockstep lines printed: $f (first 8 are shown above in the log)"
}

case "${1:-}" in
  build)    stage_build ;;
  run)      stage_run "${2:-380}" run; stage_compare ;;
  smoke)    stage_run 12 smoke ;;
  compare)  stage_compare ;;
  bench)    stage_bench "${2:-1000000}" ;;
  bench_iv) stage_bench_iv "${2:-200000}" ;;
  *) echo "usage: $0 bench [n] | bench_iv [n] | build | run [frames] | smoke | compare"; exit 2 ;;
esac
