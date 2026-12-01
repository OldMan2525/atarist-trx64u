#!/usr/bin/env bash
# S2 stall sim for the Atari ST (MegaST) port. Lives outside every repo; ~/MegaST is not touched.
#   bash ~/atarist-sim/scripts/s2.sh build        copy ~/MegaST/CORE to ~/atarist-work/megast-s2, apply
#                                          ~/atarist-sim/patches/megast-s2.patch, build the EXT_MEM sim
#   bash ~/atarist-sim/scripts/s2.sh run [n]      three n-frame runs in parallel (default 380, ~45 min), then compare
#   bash ~/atarist-sim/scripts/s2.sh run_d [n]    run d alone (~47 min), then compare
#   bash ~/atarist-sim/scripts/s2.sh compare      only the comparison
# Runs:  a = no stalls             (BRAM_MEM=2 port + st_mem_model, must equal S0 on every frame)
#        b = stalls, IKBD stalled  (must equal run a on every frame: the machine cannot see a stall)
#        c = stalls, IKBD free     (no NCO catch-up: the machine runs 37 % slow, the IKBD serial link breaks)
#        d = TRX64U clocking: IKBD free, NCO base 34 MHz catches up, stalls ~4 % of the time (inside the
#            5.6 % headroom of a 34 MHz base): the desktop f_379 must equal run a
set -euo pipefail

PLAN=~/atarist-sim
W=~/atarist-work/megast-s2
TOS=~/atarist-roms/etos192uk.img
REF=$(cd "$(dirname "${BASH_SOURCE[0]}")/../sim/reference" && pwd)   # committed reference hashes
S0=$REF/s0_out.sha256
STALL_ARGS="STALL=30 STALL_MIN=5 STALL_MAX=40 STALL_SEED=12345"

oss_env() {
  # shellcheck disable=SC1091
  source ~/tools/oss-cad-suite/environment
}

hash_frames() { ( cd "$1" && find . -type f | sort | xargs -r sha256sum ) > "$1.sha256"; }

cmp_runs() {   # $1 label, $2 reference .sha256, $3 run .sha256 -> "<label>: n compared, d differ ..."
  local res
  res=$(join -1 2 -2 2 <(sort -k2 "$2") <(sort -k2 "$3") | awk '{n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first " f : ""}')
  echo "$1: $res"
}

stage_build() {
  oss_env
  [ -f "$PLAN/patches/megast-s2.patch" ] || { echo "FATAL: $PLAN/patches/megast-s2.patch missing"; exit 1; }
  rm -rf "$W"; mkdir -p "$(dirname "$W")"
  cp -a ~/MegaST/CORE "$W"
  rm -rf "$W/sim/obj_dir" "$W/sim/rtl_sim"
  ( cd "$W" && patch -p2 --forward --quiet < "$PLAN/patches/megast-s2.patch" )
  echo "build: patch applied: $(grep -c '^+++' "$PLAN/patches/megast-s2.patch") files"
  ( cd "$W/sim" && VFLAGS="-Wno-USEBEFOREDECL -DEXT_MEM" bash ./build.sh ) > "$PLAN/s2_build.log" 2>&1 || {
    echo "FATAL: build failed:"; grep -E '%Error' "$PLAN/s2_build.log" | head -20 || true; tail -5 "$PLAN/s2_build.log"; exit 1; }
  [ -x "$W/sim/obj_dir/simst" ] || { echo "FATAL: no simst"; exit 1; }
  echo "build: OK ($(nproc) CPUs on this VM)"
}

run_one() {   # $1 = name, rest = environment for simst
  local name=$1; shift
  local out=$PLAN/s2_$name
  rm -rf "$out"; mkdir -p "$out"
  ( cd "$W/sim/obj_dir" && env "$@" ./simst "$TOS" "$FRAMES" "$out/f" ) > "$out.log" 2>&1 || {
    echo "run $name: FAILED, see $out.log"; return 1; }
  hash_frames "$out"
}

stage_run() {
  oss_env
  [ -x "$W/sim/obj_dir/simst" ] || { echo "FATAL: run build first"; exit 1; }
  echo "run: $FRAMES frames, a/b/c in parallel, started $(date +%T)"
  # shellcheck disable=SC2086
  run_one a STALL=0 &
  run_one b $STALL_ARGS IKBD_FREE=0 &
  run_one c $STALL_ARGS IKBD_FREE=1 &
  wait
  echo "run: done $(date +%T)"
  stage_compare
}

stage_run_d() {
  oss_env
  [ -x "$W/sim/obj_dir/simst" ] || { echo "FATAL: run build first"; exit 1; }
  echo "run d: $FRAMES frames, started $(date +%T)"
  run_one d STALL=9 STALL_MIN=4 STALL_MAX=12 STALL_SEED=12345 IKBD_FREE=1 NCO_BASE=34
  echo "run d: done $(date +%T)"
  stage_compare
}

stage_compare() {
  local r
  for r in a b c d; do
    [ -f "$PLAN/s2_$r.sha256" ] || continue
    echo "stall $r: $(grep -E '^stall model: [0-9]' "$PLAN/s2_$r.log" | tail -1 | sed 's/stall model: //')"
  done
  cmp_runs "a vs S0  (port + model = upstream)  " "$S0" "$PLAN/s2_a.sha256"
  cmp_runs "b vs a   (stalls, IKBD stalled)     " "$PLAN/s2_a.sha256" "$PLAN/s2_b.sha256"
  [ -f "$PLAN/s2_c.sha256" ] && cmp_runs "c vs a   (stalls, IKBD free, no NCO)" "$PLAN/s2_a.sha256" "$PLAN/s2_c.sha256"
  [ -f "$PLAN/s2_d.sha256" ] && cmp_runs "d vs a   (TRX64U clocking)          " "$PLAN/s2_a.sha256" "$PLAN/s2_d.sha256"
  local d
  for r in a b c d; do
    [ -f "$PLAN/s2_$r.sha256" ] || continue
    d=$(grep -E '\./f_379\.ppm$' "$PLAN/s2_$r.sha256" | cut -c1-16 || true)
    echo "f_379 $r: ${d:-missing}  (S0 desktop 6ffe4839a5d0bf1f)"
  done
}

FRAMES=${2:-380}
case "${1:-}" in
  build)   stage_build ;;
  run)     stage_run ;;
  run_d)   stage_run_d ;;
  compare) stage_compare ;;
  *) echo "usage: $0 build|run [frames]|compare"; exit 2 ;;
esac
