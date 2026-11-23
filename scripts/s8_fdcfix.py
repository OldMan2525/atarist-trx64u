#!/usr/bin/env python3
"""S8: copies of MegaST's fdc1772.sv / floppy.v with declarations moved ahead of their first use.
iverilog 14 (OSS CAD Suite) rejects what 11/12 accept (W used in the port list before its localparam;
sec_state / SECTOR_STATE_* used before their declaration). Logic is untouched. usage: s8_fdcfix.py <srcdir> <outdir>"""
import re, sys, os
src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)

s = open(os.path.join(src, "fdc1772.sv")).read()
names = r"(CLK_EN|FD_NUM|MODEL|EXT_MOTOR|INVERT_HEAD_RA|IMG_TYPE)"
pm = {}
def grab(m):
    pm[m.group(2)] = m.group(3).strip()
    return ""
s = re.sub(r"^(parameter)\s+" + names + r"\s*=\s*([^;]*);[^\n]*\n", grab, s, flags=re.M)
s = re.sub(r"^localparam\s+(W|WIDX)\s*=[^;]*;[^\n]*\n", "", s, flags=re.M)
assert len(pm) == 6, pm
hdr = ("module fdc1772 #(\n\tparameter CLK_EN = %s,\n\tparameter FD_NUM = %s,\n\tparameter MODEL = %s,\n\tparameter EXT_MOTOR = %s,\n"
       "\tparameter INVERT_HEAD_RA = %s,\n\tparameter IMG_TYPE = %s,\n\tlocalparam W = FD_NUM - 1,\n\tlocalparam WIDX = $clog2(FD_NUM)\n) (\n"
       % (pm["CLK_EN"], pm["FD_NUM"], pm["MODEL"], pm["EXT_MOTOR"], pm["INVERT_HEAD_RA"], "0"))
assert s.count("module fdc1772 (\n") == 1
s = s.replace("module fdc1772 (\n", hdr)
# every single-line module level reg, plus the wires that are used before they are declared, go right after the port list
hoist = ""
cut = s.index("module fdc1772_dpram")       # the dpram module of the same file is left alone
tail = s[cut:]; s = s[:cut]
for pat in (r"^localparam\b[^;\n]*;[^\n]*\n", r"^reg\b[^;\n]*;[^\n]*\n", r"^wire\s+(?:\[[^\]]*\]\s*)?(?:fd_doubleside|fd_spt|cmd_type_[1-4])\b[^;\n]*;[^\n]*\n"):
    for m in re.finditer(pat, s, flags=re.M):
        hoist += m.group(0)
    s = re.sub(pat, "", s, flags=re.M)
assert "motor_on" in hoist and "cmd_type_4" in hoist and "fd_spt" in hoist
k = s.index("\n);\n", s.index("module fdc1772")) + len("\n);\n")
s = s[:k] + hoist + s[k:] + tail
open(os.path.join(out, "fdc1772.sv"), "w").write(s)

f = open(os.path.join(src, "floppy.v")).read()
decl = ""
for pat in (r"^localparam\s+SECTOR_STATE_\w+\s*=[^;]*;[^\n]*\n", r"^reg\b[^;\n]*;[^\n]*\n"):   # every single-line reg: the later ones are used by earlier assigns
    for m in re.finditer(pat, f, flags=re.M):
        decl += m.group(0)
    f = re.sub(pat, "", f, flags=re.M)
assert "sec_state;" in decl and "SECTOR_STATE_DATA" in decl
m = re.search(r"^parameter\s+CLK_EN\s*=\s*8000;[^\n]*\n", f, flags=re.M)
assert m
f = f[:m.end()] + decl + f[m.end():]
open(os.path.join(out, "floppy.v"), "w").write(f)
print("fdcfix: wrote", out)
