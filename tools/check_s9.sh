#!/usr/bin/env bash
# S9 compile check in a Claude workspace: lint of st_core.v / layer2_atarist.v against a port-only stub of the real atarist_m65, and the two benches.
#   bash tools/check_s9.sh <atarist_m65.sv (any version with the S2+S4 ports)> [work dir]
# Needs: apt-get install -y iverilog verilator
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); R=$(dirname "$HERE")
W=${2:-/tmp/s9chk}; mkdir -p "$W"
python3 -I "$HERE/gen_stub.py" "$1" atarist_m65 > "$W/stub.v" || { echo "FATAL: gen_stub"; exit 1; }
F="$R/rtl/st_core.v $R/rtl/st_regs.v $R/rtl/st_eport.v $R/rtl/st_mem.v $R/rtl/st_ce.v $R/rtl/st_ikbd_ce.v $R/rtl/ikbd_rom_ld.v $R/rtl/st_pixw.v $R/rtl/st_font5x7.v $R/rtl/st_fdd.v $R/rtl/st_afifo_rr.v $R/rtl/st_keys.v $R/rtl/st_joy.v $R/rtl/st_mouse.v $R/rtl/st_audio.v $R/rtl/st_fdwp.v $R/rtl/st_vfb.v $R/rtl/st_midi.v $R/rtl/st_midi_rx.v $R/rtl/st_hdd.v $R/rtl/st_bmux.v"
iverilog -g2012 -o "$W/eport" "$R/sim/s9/tb_eport.v" "$R/rtl/st_eport.v" && vvp "$W/eport" | grep -E "PASS|FAIL"
iverilog -g2012 -o "$W/core" "$R/sim/s9/tb_core.v" "$W/stub.v" $F "$R/tools/unisim_stub.v" && timeout 900 vvp "$W/core" | grep -E "PASS|FAIL"
verilator --lint-only -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED --top-module st_core $W/stub.v $F "$R/tools/unisim_stub.v" 2>&1 | grep -c "%Error" || true
