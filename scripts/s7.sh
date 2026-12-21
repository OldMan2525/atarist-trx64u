#!/usr/bin/env bash
# S7 keys, mouse, joystick, audio. Lives in the work repo; build output goes to ~/atarist-plan/s7_out (ignored by git).
#   bash ~/atarist-plan/scripts/s7.sh bench     iverilog, pure RTL (no ROM, no TRX tree, no ST sim; needs only MegaST's ikbd/ps2.sv from ~/MegaST, never modified):
#                                               check 1  sim/s7/tb_keys.v   rtl/st_keys.v + rtl/st_joy.v   every printed symbol of the C64 keyboard (plain / LSHIFT / RSHIFT,
#                                                                           US and UK keymap) against an independent model of the ST keymaps, layers, chords, joystick ports
#                                               check 2 sim/s7/tb_mouse.v   rtl/st_mouse.v + rtl/st_ikbd_ce.v + ps2.sv   9 runs, quadrature counted on ps2.sv's own outputs
#                                               check 3 sim/s7/tb_audio.v   rtl/st_audio.v + rtl/st_ce.v   6 runs (stalls 0 / 2.6 / 3.6 %, a 6 ms stall, DC, a 14 ms stall)
#                                               and 4 negative controls (must FAIL). About 10-15 min with 4 cores, longer with 2.
#   bash ~/atarist-plan/scripts/s7.sh lint      verilator --lint-only -Wall of the four RTL files (side check)
#   bash ~/atarist-plan/scripts/s7.sh keys|mouse|audio   one check only
# Passes when every run prints PASS and every control prints FAIL.
set -euo pipefail

PLAN=${PLAN:-~/atarist-plan}
OUT=$PLAN/s7_out
PS2SV=${PS2SV:-~/MegaST/CORE/AtariST_MiSTer/rtl/ikbd/ps2.sv}
R=$PLAN/rtl
S=$PLAN/sim/s7

oss_env() {
  # the OSS CAD Suite's iverilog / verilator are newer than the system ones (Ubuntu's iverilog 11 cannot elaborate ps2.sv as it is): prefer it
  if [ -f ~/tools/oss-cad-suite/environment ]; then
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
  command -v iverilog >/dev/null 2>&1 || { echo "FATAL: no iverilog (scripts/s0.sh setup installs the OSS CAD Suite)"; exit 1; }
}

ivc() {   # iverilog that stops on an error and shows it (the timescale notes are dropped)
  if ! iverilog "$@" > "$OUT/ivc.log" 2>&1; then grep -v timescale "$OUT/ivc.log" | head -20; echo "FATAL: iverilog failed: $*"; exit 1; fi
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
  [ -f "$PS2SV" ] || { echo "FATAL: $PS2SV missing (MegaST upstream)"; exit 1; }
  mkdir -p "$OUT"
  # a copy of ps2.sv with the two mouse_z flags declared before their first use (older iverilog needs it; the original stays as it is)
  sed -e '/^reg *mouse_z_up;/d' -e '/^reg *mouse_z_down;/d' -e 's/^\(reg *mouse_z_up_d, mouse_z_down_d;\)/\1\nreg mouse_z_up;\nreg mouse_z_down;/' "$PS2SV" > "$OUT/ps2_copy.sv"
  PS2C="$OUT/ps2_copy.sv"
}

build_all() {
  ivc -g2012 -Wall -o "$OUT/tb_keys"  "$S/tb_keys.v"  "$R/st_keys.v" "$R/st_joy.v"
  ivc -g2012 -P tb_mouse.AM=2047 -o "$OUT/tb_mouse"     "$S/tb_mouse.v" "$R/st_mouse.v" "$R/st_ikbd_ce.v" "$PS2C"
  ivc -g2012 -P tb_mouse.AM=200  -o "$OUT/tb_mouse200"  "$S/tb_mouse.v" "$R/st_mouse.v" "$R/st_ikbd_ce.v" "$PS2C"
  ivc -g2012 -Wall -o "$OUT/tb_audio"    "$S/tb_audio.v" "$R/st_audio.v" "$R/st_ce.v"
  ivc -g2012 -P tb_audio.DCSH=9 -o "$OUT/tb_audio_dc" "$S/tb_audio.v" "$R/st_audio.v" "$R/st_ce.v"
  # negative controls: a wrong table entry, a mouse that does not wait for the previous word, a flipped Y, a point sample instead of the box filter
  sed "s/6'd62: p = K_Q;/6'd62: p = K_W;/" "$R/st_keys.v" > "$OUT/ctl_keys.v"
  ivc -g2012 -o "$OUT/tb_keys_ctl" "$S/tb_keys.v" "$OUT/ctl_keys.v" "$R/st_joy.v"
  sed "s/{n_big, 10'd0} + 18'd1024 + 18'd64/{1'b0, n_big, 9'd0}/" "$R/st_mouse.v" > "$OUT/ctl_mouse1.v"
  sed "s/wire signed \[8:0\] oy = c_q\[0\] ? cy : -cy;/wire signed [8:0] oy = c_q[0] ? -cy : cy;/" "$R/st_mouse.v" > "$OUT/ctl_mouse2.v"
  ivc -g2012 -P tb_mouse.AM=2047 -o "$OUT/tb_mouse_c1" "$S/tb_mouse.v" "$OUT/ctl_mouse1.v" "$R/st_ikbd_ce.v" "$PS2C"
  ivc -g2012 -P tb_mouse.AM=2047 -o "$OUT/tb_mouse_c2" "$S/tb_mouse.v" "$OUT/ctl_mouse2.v" "$R/st_ikbd_ce.v" "$PS2C"
  ivc -g2012 -P tb_audio.AVG=0 -o "$OUT/tb_audio_pt" "$S/tb_audio.v" "$R/st_audio.v" "$R/st_ce.v"
}

start_keys() {
  run keys     vvp "$OUT/tb_keys"
  run keys_ctl vvp "$OUT/tb_keys_ctl"
}
start_mouse() {
  run m0  vvp "$OUT/tb_mouse" +mode=0 +n=30 +cfg=0 +seed=1
  run m1  vvp "$OUT/tb_mouse" +mode=1 +n=5  +cfg=0 +seed=1
  run m2  vvp "$OUT/tb_mouse" +mode=2 +n=30 +cfg=0 +seed=3
  run m3  vvp "$OUT/tb_mouse200" +mode=3 +n=12 +cfg=0 +seed=1
  for c in 0 1 2 4 7; do run m4_$c vvp "$OUT/tb_mouse" +mode=4 +n=12 +cfg=$c +seed=$((c+10)); done
  run m_c1 vvp "$OUT/tb_mouse_c1" +mode=4 +n=8 +cfg=0 +seed=1
  run m_c2 vvp "$OUT/tb_mouse_c2" +mode=4 +n=8 +cfg=0 +seed=1
}
start_audio() {
  run a1 vvp "$OUT/tb_audio"    +tag=1 +hold=800 +len=40 +run=200000
  run a2 vvp "$OUT/tb_audio"    +tag=2 +hold=0 +run=200000
  run a3 vvp "$OUT/tb_audio"    +tag=3 +hold=800 +len=40 +long_at=70000 +long_us=6000 +run=320000 +rec=200000 +fill=0
  run a4 vvp "$OUT/tb_audio_dc" +tag=4 +hold=800 +len=40 +off=6000 +run=200000
  run a5 vvp "$OUT/tb_audio"    +tag=5 +hold=700 +len=50 +run=200000
  run a6 vvp "$OUT/tb_audio"    +tag=6 +hold=800 +len=40 +long_at=70000 +long_us=14000 +run=340000 +rec=240000 +fill=0 +under=0 +ovjump=1 +ptol=100
  run a_c vvp "$OUT/tb_audio_pt" +tag=9 +hold=800 +len=40 +run=200000
}

summary() {
  local want=$1 ok=1 n
  if [[ $want == *keys* ]]; then
    grep -h "S7 keys" "$OUT/r_keys.log" | tail -6
    if grep -q "S7 keys bench: .* PASS" "$OUT/r_keys.log"; then echo "check 1: every printed symbol (both keymaps), layers, chords, joystick: PASS"; else echo "check 1: FAIL"; ok=0; fi
    if grep -q "S7 keys bench: .* FAIL" "$OUT/r_keys_ctl.log"; then echo "check 1 control: a wrong table entry is caught (FAIL as it must): OK"; else echo "check 1 control: NOT caught"; ok=0; fi
  fi
  if [[ $want == *mouse* ]]; then
    grep -h "S7 mouse mode" "$OUT"/r_m0.log "$OUT"/r_m1.log "$OUT"/r_m2.log "$OUT"/r_m3.log "$OUT"/r_m4_*.log
    n=$(cat "$OUT"/r_m[0-4]*.log | grep -c "S7 mouse run: PASS" || true)
    if [ "$n" = 9 ]; then echo "check 2: 9 runs PASS (ps2.sv played every word completely, net steps = sum of pairs, buttons, speed, saturation): OK"; else echo "check 2: only $n of 9 runs PASS"; ok=0; fi
    if grep -q "S7 mouse run: FAIL" "$OUT/r_m_c1.log" && grep -q "S7 mouse run: FAIL" "$OUT/r_m_c2.log"; then echo "check 2 control: a mouse that does not wait / a flipped Y is caught (FAIL as it must): OK"; else echo "check 2 control: NOT caught"; ok=0; fi
  fi
  if [[ $want == *audio* ]]; then
    grep -h "S7 audio run [0-9]*: machine" "$OUT"/r_a[1-6].log
    n=$(cat "$OUT"/r_a[1-6].log | grep -c "S7 audio run [0-9]*: PASS" || true)
    grep -h "S7 audio left :" "$OUT/r_a1.log" "$OUT/r_a5.log" || true
    if [ "$n" = 6 ]; then echo "check 3: 6 runs PASS (pitch, level, no step, 2 MHz averaged away, pairs = machine time, fill band, DC, 6 ms and 14 ms stalls): OK"; else echo "check 3: only $n of 6 runs PASS"; ok=0; fi
    if grep -q "S7 audio run 9: FAIL" "$OUT/r_a_c.log"; then echo "check 3 control: a point sample instead of the box average is caught (FAIL as it must): OK"; else echo "check 3 control: NOT caught"; ok=0; fi
  fi
  [ $ok = 1 ] && echo "S7 bench: PASS" || { echo "S7 bench: FAIL"; return 1; }
}

stage_lint() {
  oss_env
  command -v verilator >/dev/null 2>&1 || { echo "FATAL: no verilator"; exit 1; }
  local f extra=""
  # -Wno-PROCASSINIT exists only in Verilator 5.055 and later (initial values on regs an always block assigns: intended, FPGA power-up values)
  if verilator --lint-only -Wno-PROCASSINIT "$R/st_joy.v" --top-module st_joy >/dev/null 2>&1; then extra="-Wno-PROCASSINIT"; fi
  for f in st_keys st_joy st_mouse st_audio; do
    verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSED -Wno-WIDTH $extra "$R/$f.v" --top-module "$f"
  done
  echo "lint st_keys st_joy st_mouse st_audio: clean"
}

case "${1:-}" in
  bench) rm -rf "$OUT"; prep; build_all; start_keys; start_mouse; start_audio; wait; summary "keys mouse audio" ;;
  keys)  prep; mkdir -p "$OUT"; build_all; start_keys; wait; summary "keys" ;;
  mouse) prep; mkdir -p "$OUT"; build_all; start_mouse; wait; summary "mouse" ;;
  audio) prep; mkdir -p "$OUT"; build_all; start_audio; wait; summary "audio" ;;
  lint)  stage_lint ;;
  *) echo "usage: s7.sh bench|keys|mouse|audio|lint"; exit 1 ;;
esac
