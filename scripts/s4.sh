#!/usr/bin/env bash
# S4 IKBD ROM load path. Lives in the work repo; build output goes to ~/atarist-plan/s4_out (ignored by git).
#   bash ~/atarist-plan/scripts/s4.sh bench          check 1: iverilog bench of ikbd_rom_ld + MCU_BIROM (EXT_LOAD=1): load, reload, blank,
#                                                    timeout, st_idle gating, hold covers the load, with a negative control (seconds)
#   bash ~/atarist-plan/scripts/s4.sh build          check 2: two sims from ~/MegaST/CORE (never modified), both with -DKBD_TRACE:
#                                                    ref = pristine upstream (the S0 sim), ext = S2 patch + S4 patch, ROM through the port
#   bash ~/atarist-plan/scripts/s4.sh run [n]        n frames (default 130, ~15 min), three runs in parallel: ref + key press, ext + key press,
#                                                    ref without a key (control: the key must add bytes); then compare
#   bash ~/atarist-plan/scripts/s4.sh compare        only the comparison
# Check 2 passes when the "IKBD byte xx" lines of ext equal ref (same bytes, same order, key press included), the key run differs from
# the no-key control, and the loader's byte sum equals the sum of ikbd.hex. All frames are also compared (they should be identical too:
# the load finishes while the machine is still in its power-on reset).
set -euo pipefail

PLAN=~/atarist-plan
OUT=$PLAN/s4_out
TOS=~/atarist-roms/etos192uk.img
WR=~/atarist-work/megast-s4ref
WE=~/atarist-work/megast-s4
KEY=${KEY:-57}            # ST matrix index (column*8 + row); 57 = scancode $39 (space) if the matrix is the scancode order
KEY_AT=${KEY_AT:-100}

oss_env() {
  [ -f ~/tools/oss-cad-suite/environment ] || { echo "FATAL: OSS CAD Suite missing (scripts/s0.sh setup)"; exit 1; }
  # shellcheck disable=SC1091
  source ~/tools/oss-cad-suite/environment
}

stage_bench() {
  oss_env
  mkdir -p "$OUT"
  local src="$PLAN/sim/s4/tb_ikbd_ld.v $PLAN/rtl/ikbd_rom_ld.v"
  local birom="$WE/AtariST_MiSTer/rtl/ikbd/rom/MCU_BIROM.v"
  [ -f "$birom" ] || { echo "bench: the patched MCU_BIROM.v comes from the build stage; running it first"; stage_build; }
  # shellcheck disable=SC2086
  iverilog -g2012 -o "$OUT/tb_ikbd_ld" $src "$birom"
  vvp "$OUT/tb_ikbd_ld" | tee "$OUT/bench.log" | grep -E 'FAIL|case|PASS|read back' || true
  # negative control: bytes of a line in the wrong order must be caught
  sed 's/ld_a <= {line, bi}/ld_a <= {line, ~bi}/' "$PLAN/rtl/ikbd_rom_ld.v" > "$OUT/bad_ld.v"
  iverilog -g2012 -o "$OUT/tb_ikbd_ld_bad" "$PLAN/sim/s4/tb_ikbd_ld.v" "$OUT/bad_ld.v" "$birom"
  local nf; nf=$(vvp "$OUT/tb_ikbd_ld_bad" | grep -c FAIL || true)
  if [ "$nf" -gt 0 ]; then echo "bench control: byte-order fault caught ($nf FAIL lines): OK"; else echo "FATAL: bench control did not fire"; exit 1; fi
}

stage_build() {
  oss_env
  [ -f "$PLAN/patches/megast-s4.patch" ] || { echo "FATAL: patches/megast-s4.patch missing (git pull)"; exit 1; }
  rm -rf "$WR" "$WE"; mkdir -p "$(dirname "$WR")"
  cp -a ~/MegaST/CORE "$WR"; rm -rf "$WR/sim/obj_dir" "$WR/sim/rtl_sim"
  cp -a ~/MegaST/CORE "$WE"; rm -rf "$WE/sim/obj_dir" "$WE/sim/rtl_sim"
  ( cd "$WE" && patch -p2 --forward --quiet < "$PLAN/patches/megast-s2.patch" && patch -p2 --forward --quiet < "$PLAN/patches/megast-s4.patch" )
  cp "$PLAN/rtl/ikbd_rom_ld.v" "$WE/sim/"
  echo "build: patches applied (s2, s4)"
  ( cd "$WR/sim" && VFLAGS="-Wno-USEBEFOREDECL -DKBD_TRACE" bash ./build.sh ) > "$PLAN/s4_build_ref.log" 2>&1 || {
    echo "FATAL: ref build failed:"; grep -E '%Error' "$PLAN/s4_build_ref.log" | head -20 || true; tail -5 "$PLAN/s4_build_ref.log"; exit 1; }
  ( cd "$WE/sim" && VFLAGS="-Wno-USEBEFOREDECL -DEXT_MEM -DIKBD_EXT -DKBD_TRACE" bash ./build.sh ) > "$PLAN/s4_build_ext.log" 2>&1 || {
    echo "FATAL: ext build failed:"; grep -E '%Error' "$PLAN/s4_build_ext.log" | head -20 || true; tail -5 "$PLAN/s4_build_ext.log"; exit 1; }
  [ -x "$WR/sim/obj_dir/simst" ] && [ -x "$WE/sim/obj_dir/simst" ] || { echo "FATAL: no simst"; exit 1; }
  echo "build: OK (ref + ext)"
}

hash_frames() { ( cd "$1" && find . -type f -name '*.ppm' | sort | xargs -r sha256sum ) > "$1.sha256"; }

run_one() {   # $1 name, $2 sim dir, rest = environment
  local name=$1 dir=$2; shift 2
  local out=$OUT/$name
  rm -rf "$out"; mkdir -p "$out"
  ( cd "$dir/sim/obj_dir" && env "$@" ./simst "$TOS" "$FRAMES" "$out/f" ) > "$OUT/$name.log" 2>&1 || {
    echo "run $name: FAILED, see $OUT/$name.log"; return 1; }
  hash_frames "$out"
}

stage_run() {
  oss_env
  [ -x "$WR/sim/obj_dir/simst" ] && [ -x "$WE/sim/obj_dir/simst" ] || { echo "FATAL: run build first"; exit 1; }
  [ -f "$TOS" ] || { echo "FATAL: $TOS missing"; exit 1; }
  mkdir -p "$OUT"
  echo "run: $FRAMES frames, key $KEY at frame $KEY_AT, started $(date +%T)"
  run_one ref  "$WR" KEY_AT="$KEY_AT" KEY="$KEY" &
  run_one ext  "$WE" KEY_AT="$KEY_AT" KEY="$KEY" &
  run_one ref0 "$WR" &
  wait
  echo "run: done $(date +%T)"
  stage_compare
}

bytes_of() { { grep -E '^IKBD byte ' "$OUT/$1.log" || true; } | sed 's/^IKBD byte //' | tr '\n' ' '; }

stage_compare() {
  local f
  for f in ref ext ref0; do [ -f "$OUT/$f.log" ] || { echo "FATAL: run first ($f.log missing)"; exit 1; }; done
  local br be b0 nr ne n0
  for f in ref ext ref0; do echo "log $f: $(wc -l < "$OUT/$f.log") lines, $(grep -c 'IKBD byte' "$OUT/$f.log" || true) IKBD byte lines, last: $(tail -n1 "$OUT/$f.log" | cut -c1-70)"; done
  br=$(bytes_of ref); be=$(bytes_of ext); b0=$(bytes_of ref0)
  nr=$(echo "$br" | wc -w); ne=$(echo "$be" | wc -w); n0=$(echo "$b0" | wc -w)
  echo "IKBD bytes: ref $nr, ext $ne, ref without key $n0"
  echo "ref: $br"
  echo "ext: $be"
  if [ "$br" = "$be" ] && [ "$nr" -gt 0 ]; then echo "check 2a: ext = ref, same $nr bytes in the same order: OK"; else echo "check 2a: ext DIFFERS from ref: FAIL"; fi
  if [ "$br" != "$b0" ]; then echo "check 2b: the key press adds bytes (ref $nr vs $n0 without): OK"; else echo "check 2b: no bytes from the key press, the test sees nothing (try KEY=<other index>): FAIL"; fi
  local hs ls
  hs=$(python3 -I -c "
b=[int(x,16) for x in open('$HOME/MegaST/CORE/AtariST_MiSTer/rtl/ikbd/rom/ikbd.hex').read().split()]
print('%d bytes, sum %04x' % (len(b), sum(b) & 0xffff))")
  ls=$(grep -E '^S4 ikbd_rom_ld: ' "$OUT/ext.log" | head -3 | tr '\n' ' ')
  echo "loader: $ls"
  echo "ikbd.hex: $hs"
  case "$ls" in *"loaded 4096 bytes, sum ${hs##* }"*) echo "check 2c: loader sum = ikbd.hex sum: OK" ;; *) echo "check 2c: loader sum differs or the loader did not finish: FAIL" ;; esac
  local res
  res=$(join -1 2 -2 2 <(sort -k2 "$OUT/ref.sha256") <(sort -k2 "$OUT/ext.sha256") | awk '{n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first " f : ""}')
  echo "frames ext vs ref: $res"
}

FRAMES=${2:-130}
case "${1:-}" in
  bench)   stage_bench ;;
  build)   stage_build ;;
  run)     stage_run ;;
  compare) stage_compare ;;
  *) echo "usage: $0 bench|build|run [frames]|compare"; exit 2 ;;
esac
