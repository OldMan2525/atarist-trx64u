#!/usr/bin/env bash
# S8 floppy sector server (rtl/st_fdd.v). Lives in the work repo; build output goes to ~/atarist-plan/s8_out (ignored by git).
#   bash ~/atarist-plan/scripts/s8.sh bench    iverilog, no ST sim, no ROM, no TRX tree. Needs only MegaST's pristine
#                                              ~/MegaST/CORE/AtariST_MiSTer/rtl/fdc1772/{fdc1772.sv,floppy.v} (never modified):
#                                              check 1  sim/s8/tb_st_fdd.v FDC=0   randomised protocol model on a gated clock (3 seeds, different e_ port / stall mixes)
#                                              check 2  sim/s8/tb_st_fdd.v FDC=1   the real fdc1772 driven like a 68000 drives a WD1772 (8 scenarios, one process each)
#                                              and 3 negative controls (must FAIL). Several minutes with 2 cores (check 2 is the long one).
#   bash ~/atarist-plan/scripts/s8.sh rand|fdc   one check only
#   bash ~/atarist-plan/scripts/s8.sh lint       verilator --lint-only -Wall of st_fdd.v (side check)
# Passes when every run prints PASS and every control prints FAIL.
set -euo pipefail

PLAN=${PLAN:-~/atarist-plan}
OUT=$PLAN/s8_out
FDCDIR=${FDCDIR:-~/MegaST/CORE/AtariST_MiSTer/rtl/fdc1772}
R=$PLAN/rtl
S=$PLAN/sim/s8

oss_env() {
  # the OSS CAD Suite's iverilog is newer than Ubuntu's iverilog 11: prefer it
  if [ -f ~/tools/oss-cad-suite/environment ]; then
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
  command -v iverilog >/dev/null 2>&1 || { echo "FATAL: no iverilog (scripts/s0.sh setup installs the OSS CAD Suite)"; exit 1; }
}

ivc() {   # iverilog that stops on an error and shows it (the timescale and port-width notes of fdc1772.sv are dropped)
  if ! iverilog "$@" > "$OUT/ivc.log" 2>&1; then grep -vE 'timescale|Pruning|expects 9 bits' "$OUT/ivc.log" | head -20; echo "FATAL: iverilog failed: $*"; exit 1; fi
}

JOBS=0
MAXJ=$(nproc 2>/dev/null || echo 2)
run() {   # run <tag> <cmd...>: background, log in $OUT/r_<tag>.log
  local tag=$1; shift
  ( "$@" > "$OUT/r_$tag.log" 2>&1 || true ) &
  JOBS=$((JOBS+1)); if [ "$JOBS" -ge "$MAXJ" ]; then wait -n || true; JOBS=$((JOBS-1)); fi
}

prep() {
  oss_env
  [ -f "$FDCDIR/fdc1772.sv" ] && [ -f "$FDCDIR/floppy.v" ] || { echo "FATAL: $FDCDIR/fdc1772.sv or floppy.v missing (MegaST upstream)"; exit 1; }
  mkdir -p "$OUT"
}

build_rand() {
  ivc -g2012 -Wall -P tb_st_fdd.FDC=0 -s tb_st_fdd -o "$OUT/tb_rand" "$S/tb_st_fdd.v" "$R/st_fdd.v" "$R/st_afifo_rr.v" "$R/st_ce.v"
}
build_fdc() {
  # iverilog 14 wants declarations before use: build from fixed copies of the two MegaST files (originals untouched)
  python3 -I "$PLAN/scripts/s8_fdcfix.py" "$FDCDIR" "$OUT/fdcfix" || { echo "FATAL: s8_fdcfix.py failed"; exit 1; }
  ivc -g2012 -P tb_st_fdd.FDC=1 -s tb_st_fdd -o "$OUT/tb_fdc" "$S/tb_st_fdd.v" "$R/st_fdd.v" "$R/st_afifo_rr.v" "$R/st_ce.v" "$OUT/fdcfix/fdc1772.sv" "$OUT/fdcfix/floppy.v"
}

start_rand() {
  run r1 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=1 +rounds=12 +ops=100
  run r2 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=2 +rounds=8 +ops=80 +rdy=25 +lat=20 +hold=10
  run r3 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=3 +rounds=8 +ops=80 +rdy=100 +lat=0 +hold=0 +flushp=6
  run c1 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=1 +rounds=3 +ops=60 +ctrl=1
  run c2 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=1 +rounds=3 +ops=60 +ctrl=2
  run c3 stdbuf -oL vvp -n "$OUT/tb_rand" +seed=1 +rounds=3 +ops=60 +ctrl=3
}
start_fdc() {
  local n
  for n in 1 2 3 4 5 6 7 8; do run f$n stdbuf -oL vvp -n "$OUT/tb_fdc" +only=$n; done
}

summary() {
  local want=$1 ok=1 n
  if [[ $want == *rand* ]]; then
    grep -h "S8 rand: .* operations" "$OUT"/r_r1.log "$OUT"/r_r2.log "$OUT"/r_r3.log | cut -c1-220
    n=$(cat "$OUT"/r_r[1-3].log | grep -c "S8 rand: PASS" || true)
    if [ "$n" = 3 ]; then echo "check 1: 3 runs PASS (every read = reference, slots = reference, dirty log, counters, announced sizes, protocol; machine resets in mid transfer, log overflow, flush in an announcement): OK"; else echo "check 1: only $n of 3 runs PASS"; grep -h "S8 FAIL\|S8 log\|S8 checkpoint" "$OUT"/r_r[1-3].log | head -8; ok=0; fi
    n=0
    for c in c1 c2 c3; do if grep -q "S8 rand: FAIL" "$OUT/r_$c.log"; then n=$((n+1)); fi; done
    if [ "$n" = 3 ]; then echo "check 1 control: byte-swapped data / wrong track / ignored read-only flag are caught (FAIL as they must): OK"; else echo "check 1 control: only $n of 3 caught"; ok=0; fi
  fi
  if [[ $want == *fdc* ]]; then
    grep -h "S8 fdc   \(read\|write\)\|S8 fdc: .* sector reads" "$OUT"/r_f[1-8].log | cut -c1-160
    n=$(cat "$OUT"/r_f[1-8].log | grep -c "S8 fdc: PASS" || true)
    if [ "$n" = 8 ]; then echo "check 2: 8 scenarios PASS (720K/800K/880K by BPB, no BPB, application size, single sided, write protect, eject; real fdc1772 reads and writes through the server): OK"; else echo "check 2: only $n of 8 scenarios PASS"; grep -h "S8 FAIL\|S8 fdc.*differ\|S8 log\|S8 fdc:" "$OUT"/r_f[1-8].log | grep -v "PASS" | head -8; ok=0; fi
  fi
  [ $ok = 1 ] && echo "S8 bench: PASS" || { echo "S8 bench: FAIL"; return 1; }
}

stage_lint() {
  oss_env
  command -v verilator >/dev/null 2>&1 || { echo "FATAL: no verilator"; exit 1; }
  local extra=""
  # -Wno-PROCASSINIT exists only in Verilator 5.055 and later (initial values on regs an always block assigns: intended, FPGA power-up values)
  if verilator --lint-only -Wno-PROCASSINIT "$R/st_joy.v" --top-module st_joy >/dev/null 2>&1; then extra="-Wno-PROCASSINIT"; fi
  verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTH $extra "$R/st_fdd.v" "$R/st_afifo_rr.v" --top-module st_fdd
  echo "lint st_fdd st_afifo_rr: clean"
}

case "${1:-}" in
  bench) rm -rf "$OUT"; prep; build_rand; build_fdc; start_rand; start_fdc; wait; summary "rand fdc" ;;
  rand)  prep; mkdir -p "$OUT"; build_rand; start_rand; wait; summary "rand" ;;
  fdc)   prep; mkdir -p "$OUT"; build_fdc; start_fdc; wait; summary "fdc" ;;
  lint)  stage_lint ;;
  *) echo "usage: s8.sh bench|rand|fdc|lint"; exit 1 ;;
esac
