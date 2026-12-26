#!/usr/bin/env bash
# S21: the whole-core keyboard bench. Needs verilator 5, ghdl, m68k-linux-gnu-as (binutils-m68k-linux-gnu) and a MegaST checkout at the pinned commit
# (its ikbd.hex is only read, never copied into a repo).      sim/s21/sys/run.sh <MegaST dir> [work dir]
set -euo pipefail
R=$(cd "$(dirname "$0")/../../.." && pwd); M=$(cd "$1" && pwd)/CORE; W=${2:-/tmp/s21sys}
rm -rf "$W"; mkdir -p "$W/rtl/src"; cd "$W"
for f in $(grep -v -e '^#' -e '^$' "$R/scripts/s1_files.txt"); do mkdir -p "rtl/src/$(dirname "$f")"; cp "$M/$f" "rtl/src/$f"; done
python3 -I "$R/tools/s9_fold.py" "$R" > rtl/megast-trx.patch 2>/dev/null; python3 -I "$R/trx/mono/mk_st_src.py" rtl st
grep -rl 'ifn\?def VERILATOR' st | xargs sed -i 's/`ifdef VERILATOR/`ifdef VERILATOR_UPSTREAM_SIM/; s/`ifndef VERILATOR/`ifndef VERILATOR_UPSTREAM_SIM/'
sed -i -E 's/^wire \[11:0\] (hstart|hend|vstart|vend)\[8\] *= *(.*);/wire [11:0] \1[8]; assign \1 = \2;/' st/verilog/atarist_m65.sv
m68k-linux-gnu-as -m68000 -o v.o "$R/sim/s21/sys/kbd.s"; m68k-linux-gnu-ld -e 0 -Ttext 0xFC0000 -o v.elf v.o; m68k-linux-gnu-objcopy -O binary v.elf v.bin
python3 -c 'print("\n".join("%02x" % b for b in open("v.bin","rb").read()))' > kbd.hex; cp "$M/AtariST_MiSTer/rtl/ikbd/rom/ikbd.hex" .
A=st/AtariST_MiSTer/rtl
own=$(for f in st_core st_regs st_eport st_mem st_ce st_ikbd_ce ikbd_rom_ld st_pixw st_font5x7 st_fdd st_afifo_rr st_keys st_joy st_mouse st_audio st_fdwp st_vfb st_midi st_midi_rx st_hdd st_bmux; do echo "$R/rtl/$f.v"; done)
src=$(sed -n '/^FILES="/,/"$/p' "$M/sim/build.sh" | sed 's/^FILES="//; s/"$//; s|rtl_sim/wf1772ip.v|'"$R"'/tools/wf_stub.v|; s|rtl_sim/verilog|st/verilog|g; s|\$R|'$A'|g')
[ -f "$R/tools/wf_stub.v" ]
sed '/^module ODDR/,/^endmodule/d' "$M/sim/sim_stubs.v" > stubs.v
verilator --binary --timing -O3 --x-assign fast --no-assert --top-module tb_kbd -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-LATCH \
  -Wno-COMBDLY -Wno-INITIALDLY -Wno-TIMESCALEMOD -Wno-MULTITOP -Wno-BLKANDNBLK -I$A/ikbd/hd63701 -CFLAGS "-O2" -j 2 --Mdir obj \
  $src stubs.v "$R/tools/unisim_stub.v" $own "$R/sim/s21/sys/tb_kbd.v" ${SIMX:-} > build.log 2>&1 || { grep -E '%Error|error:' build.log | head -20; exit 1; }
time ./obj/Vtb_kbd ${ARGS:-}
