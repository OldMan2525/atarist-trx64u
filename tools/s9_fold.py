#!/usr/bin/env python3
"""S9: rebuilds cores/atarist/rtl/megast-trx.patch (the RTL changes to the vendored MegaST, apply in rtl/src with patch -p2) from the work repo's patches:
   1. patches/megast-s2.patch  -> only CORE/verilog/atarist_m65.sv     (S2: BRAM_MEM = 2, the mem_* port)
   2. patches/megast-s4.patch  -> only the RTL files (ikbd/HD63701.v, ikbd/ikbd.sv, ikbd/rom/MCU_BIROM.v, verilog/atarist_m65.sv)   (S4: IKBD ROM load port)
   3. patches/megast-s9.patch  -> verilog/atarist_m65.sv                (S9: tos192k follows tos192k_in with BRAM_MEM = 2)
   4. patches/megast-s14.patch -> verilog/atarist_m65.sv                (S14: the Viking card with BRAM_MEM = 2, its reads off the port; if present)
   5. patches/megast-s20.patch -> verilog/acsi_ctrl.sv                 (S20: the hard disks answer INQUIRY as "C64U    HARDDISK 0/1  C64U")
in that order (each is made against the tree the one before leaves). Sim files (sim/*) are not part of it.
    python3 -I tools/s9_fold.py <work repo> > megast-trx.patch"""
import re, sys, os
plan = sys.argv[1]
RTL = ("CORE/verilog/atarist_m65.sv", "CORE/AtariST_MiSTer/rtl/ikbd/hd63701/HD63701.v", "CORE/AtariST_MiSTer/rtl/ikbd/ikbd.sv",
       "CORE/AtariST_MiSTer/rtl/ikbd/rom/MCU_BIROM.v")

def split(text):
    parts = re.split(r'(?m)^(?=diff -)', text)
    return [p for p in parts if p.startswith("diff ")]

def name(p):
    m = re.search(r'(?m)^\+\+\+ new/(\S+)', p)
    return m.group(1) if m else None

out = []
for fn, only in (("megast-s2.patch", ("CORE/verilog/atarist_m65.sv",)), ("megast-s4.patch", RTL), ("megast-s9.patch", ("CORE/verilog/atarist_m65.sv",)),
                 ("megast-s14.patch", ("CORE/verilog/atarist_m65.sv",)), ("megast-s20.patch", ("CORE/verilog/acsi_ctrl.sv",))):
    if not os.path.exists(os.path.join(plan, "patches", fn)) and fn == "megast-s14.patch":
        continue                                   # S14 (Viking): made on the VM by scripts/s14.sh mkpatch, committed from the paste
    t = open(os.path.join(plan, "patches", fn)).read()
    got = [p for p in split(t) if name(p) in only]
    names = [name(p) for p in got]
    sys.stderr.write("s9_fold: %s: %s\n" % (fn, ", ".join(n.replace("CORE/", "") for n in names)))
    if fn == "megast-s4.patch" and sorted(names) != sorted(RTL):
        sys.exit("s9_fold: megast-s4.patch does not hold exactly the four RTL files")
    out += got
sys.stdout.write("".join(p if p.endswith("\n") else p + "\n" for p in out))
