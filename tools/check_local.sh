#!/usr/bin/env bash
# Compile check of MegaST's Verilator sim in a Claude workspace (no GHDL, no ROMs there, so it only
# builds; the runs happen on the VM with scripts/s*.sh).
#   bash tools/check_local.sh <MegaST CORE dir> <build dir> [VFLAGS]
# e.g. bash tools/check_local.sh ~/work/new/CORE ~/work/build_ext "-DEXT_MEM"
# Differences to sim/build.sh: WF1772IP (VHDL, needs GHDL) is stubbed by tools/wf_stub.v, and four
# `wire x[8] = '{...}` lines of atarist_m65.sv are rewritten for Verilator < 5.03x (Ubuntu's 5.020).
# Needs: apt-get install -y verilator
set -e
T=$(readlink -f "$1"); B=$2; V=${3:-}
HERE=$(dirname "$(readlink -f "$0")")
rm -rf "$B"; mkdir -p "$B"; cd "$B"
cp -r "$T/AtariST_MiSTer" "$T/verilog" .
grep -rl 'ifn\?def VERILATOR' . | xargs sed -i 's/`ifdef VERILATOR/`ifdef VERILATOR_UPSTREAM_SIM/; s/`ifndef VERILATOR/`ifndef VERILATOR_UPSTREAM_SIM/'
sed -i -E 's/^wire \[11:0\] (hstart|hend|vstart|vend)\[8\] *= *(.*);/wire [11:0] \1[8]; assign \1 = \2;/' verilog/atarist_m65.sv
R=AtariST_MiSTer/rtl
FILES=$(sed -n '/^FILES="/,/"$/p' "$T/sim/build.sh" | sed 's/^FILES="//; s/"$//; s|rtl_sim/wf1772ip.v|'"$HERE"'/wf_stub.v|; s|rtl_sim/verilog|verilog|g; s|\$R|'$R'|g')
cp "$T"/sim/*.v "$T"/sim/*.sv "$T"/sim/*.cpp "$T"/sim/*.h . 2>/dev/null || true
EXTRA=$(sed -n 's/.*\$FILES sim_stubs.v \(.*\) tb_top.sv tb.cpp.*/\1/p' "$T/sim/build.sh")
# S3: ST_RT=<dir with st_rt.v st_mem.v st_ce.v> MIG=<mig_ui_model.v> adds the real st_mem as a second model (as sim/build.sh does)
RT_CFLAGS=""; RT_LD=""
if [ -n "${ST_RT:-}" ]; then
  cp "$ST_RT"/st_rt_eng.h . 2>/dev/null || cp "$T"/sim/st_rt_eng.h .
  verilator --cc --no-assert -O1 --prefix Vst_rt --top-module st_rt -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    --Mdir obj_rt "$ST_RT/st_rt.v" "$ST_RT/st_mem.v" "$ST_RT/st_ce.v" "$MIG" > rt.log 2>&1 || { grep -E '%Error' rt.log | head; exit 1; }
  make -C obj_rt -f Vst_rt.mk Vst_rt__ALL.a > obj_rt.log 2>&1 || { tail -20 obj_rt.log; exit 1; }
  RT_CFLAGS="-DST_RT -I$PWD/obj_rt"; RT_LD="$PWD/obj_rt/Vst_rt__ALL.a"
fi
# shellcheck disable=SC2086
verilator --cc --exe --build -j 8 -O1 --no-assert --top-module tb_top $V -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH \
  -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-LATCH -Wno-COMBDLY -Wno-INITIALDLY -Wno-TIMESCALEMOD -Wno-MULTITOP -Wno-BLKANDNBLK \
  --timescale 1ns/1ns -I$R/ikbd/hd63701 $FILES sim_stubs.v $EXTRA tb_top.sv tb.cpp ${RT_CFLAGS:+-CFLAGS "$RT_CFLAGS" -LDFLAGS "$RT_LD"} -o simst > build.log 2>&1 \
  || { grep -E '%Error' build.log | head -20; exit 1; }
echo "check_local: OK, $B/obj_dir/simst"
