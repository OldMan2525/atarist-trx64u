#!/usr/bin/env python3
"""S9: the Atari ST core's own copy of the host files (cores/atarist/mono/host) out of the Amiga 1200's copy, with the three edits that bring in
the ST's base clock. Every edit must match exactly once, else this stops (the host copy changed: follow it by hand).
    python3 -I tools/mk_host.py <TRX tree root> [<the A1200's host copy>]
S20: MultiCore 0.3.8 has no cores/amiga1200 any more (it moved to trx64-mc/amiga); tools/gen_tree.py takes the copy out of the tag v0.3.7 and names it. Also
S20: host_edits.py (pix_layer.v, av_rgb.v: the Viking picture) and the core boot ROM (host/bootrom_core_pkg.vhd, T320: the copy's own waits for the host's fast start marker).
Idempotent: the destination is rebuilt from the Amiga's copy every time. The edits to top.v:
  1. mmcm_ddr: CLKOUT3_DIVIDE(29) (VCO 1000 MHz -> 34.483 MHz) and CLKOUT3 -> st_mmcm (unbuffered: st_core.v puts BUFG and BUFGCEs on it)
  2. the wire st_mmcm
  3. the layer2 instance gets .st_base_raw(st_mmcm)"""
import os, shutil, sys
root = sys.argv[1]
src = sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, "cores/amiga1200/mono/host")
dst = os.path.join(root, "cores/atarist/mono/host")
if not os.path.isdir(src):
    sys.exit("mk_host: %s missing" % src)
if os.path.isdir(dst):
    shutil.rmtree(dst)
shutil.copytree(src, dst)
p = os.path.join(dst, "top.v")
s = open(p).read()

def sub1(a, b):
    global s
    n = s.count(a)
    if n != 1:
        sys.exit("mk_host: top.v: expected exactly one match, found %d: %r" % (n, a[:80]))
    s = s.replace(a, b)

sub1("        .CLKOUT2_DIVIDE(10)                                               // 100 MHz\n",
     "        .CLKOUT2_DIVIDE(10),                                              // 100 MHz\n"
     "        .CLKOUT3_DIVIDE(29)                                               // 34.483 MHz: the Atari ST's base clock (S9, PLAN S5 option a)\n")
sub1(".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(),",
     ".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(st_mmcm),")
sub1("    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n",
     "    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n"
     "    wire st_mmcm;                                                      // the Atari ST base clock (unbuffered, goes to layer2 as st_base_raw)\n")
sub1("    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n",
     "    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n"
     "        .st_base_raw(st_mmcm),\n")
open(p, "w").write(s)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
import hashlib, host_edits
host_edits.edit(dst)
o = os.path.join(dst, "overlay.v"); ot = open(o).read()
if ot.count('"../cores/amiga/mono/host/mem/') + ot.count('"../cores/amiga1200/mono/host/mem/') != 2:
    sys.exit("mk_host: overlay.v: expected the two font paths of the Amiga's copy")
open(o, "w").write(ot.replace("../cores/amiga1200/mono/host/mem/", "../cores/atarist/mono/host/mem/").replace("../cores/amiga/mono/host/mem/", "../cores/atarist/mono/host/mem/"))
rom = open(os.path.join(root, "host/bootrom_core_pkg.vhd"), "rb").read()
blob = hashlib.sha1(b"blob %d\0" % len(rom) + rom).hexdigest()
if blob != "886c4cff075681ba3df1a55db1cf78de51772815":
    sys.exit("mk_host: host/bootrom_core_pkg.vhd is not the core boot ROM this was made for (blob %s)" % blob)
open(os.path.join(dst, "bootrom_pkg.vhd"), "wb").write(rom)
f = os.path.join(dst, "FROM")
t = open(f).read()
t += ("\nS9 (Atari ST core, 2026-11-23): this directory is the Amiga 1200's copy (cores/amiga1200/mono/host) made by tools/mk_host.py of the atarist work repo,\n"
      "with three edits in top.v: mmcm_ddr CLKOUT3 = 34.483 MHz (CLKOUT3_DIVIDE 29, wire st_mmcm) and .st_base_raw(st_mmcm) on the layer2 instance.\n"
      "S20 (2026-12-26): taken from MultiCore v0.3.7 (the last with cores/amiga1200); pix_layer.v and av_rgb.v edited by tools/host_edits.py (a write of PX_FRONT drops an\n"
      "armed page flip; RGB565 pictures up to 1280 wide on HDMI and the A/V port); overlay.v: the font paths name this folder; bootrom_pkg.vhd = host/bootrom_core_pkg.vhd (T320).\n"
      "Nothing else differs from cores/amiga1200/mono/host.\n")
open(f, "w").write(t)
print("mk_host: %s written (3 edits in top.v)" % dst)
