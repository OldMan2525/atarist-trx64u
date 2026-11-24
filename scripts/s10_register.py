#!/usr/bin/env python3
# S10: ONE idempotent registration of the Atari ST core's application in a TRX64U-MultiCore tree (release 0.2.0 way, docs/dev/core-app-guide.md
# "Registering the core: the checklist" and the skill's section 6c). Every edit is matched exactly once (FATAL: otherwise) and is skipped when its
# marker is already there, so the script is safe to run twice. Usage: s10_register.py <trx-tree> [<work-repo>]
# What it does: copies coreapp/atarist.cc, atarist_regs.h and tests/test_atarist.cc of the work repo into the tree; adds the optional read-only /
# size registers to the base's window-slot record (winslot.h/.cc, zero = the Amiga's behaviour); registers the core in cores.h, table.cc, the
# app Makefile, both BLUEPRINT_CORES lists, check_core_id.py, the test harness (cores.txt, run.sh, test_desc.cc) and romreq_table.inc.
# NOT touched (the user's rules): tools/d24_ledger.txt (check_d24.py is red for the new file until Alex adds ledger lines: say so in the PR).
# NOT done here (PLAN.md S13): the logo, LICENSING/PROVENANCE/CORES rows, docs/manual ROM row, release notes.
import os, re, sys

root = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else None
work = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if not root or not os.path.isdir(os.path.join(root, "coreapp", "src")):
    print("FATAL: %s is not a TRX64U-MultiCore tree (no coreapp/src)" % root)
    sys.exit(1)
changed = []
pending = {}          # rel path -> new text: nothing is written before every edit has matched (a FATAL leaves the tree as it was)
pending_bin = {}      # rel path -> bytes (the files copied from the work repo)


def fatal(msg):
    print("FATAL: " + msg)
    sys.exit(1)


def rd(rel):
    if rel in pending:
        return pending[rel]
    p = os.path.join(root, rel)
    if not os.path.isfile(p):
        fatal("%s: missing" % rel)
    with open(p, encoding="utf-8") as f:
        return f.read()


def wr(rel, text):
    pending[rel] = text
    changed.append(rel)


def rw(rel, old, new, marker):
    """Replace `old` (exactly once) by `new` in rel; skipped when `marker` is already in the file."""
    t = rd(rel)
    if marker in t:
        return
    n = t.count(old)
    if n != 1:
        fatal("%s: anchor found %d times (want 1): %r" % (rel, n, old[:90]))
    wr(rel, t.replace(old, new))


def copy(src_rel, dst_rel):
    s = os.path.join(work, src_rel)
    d = os.path.join(root, dst_rel)
    if not os.path.isfile(s):
        fatal("work repo file missing: %s" % s)
    data = open(s, "rb").read()
    if os.path.isfile(d) and open(d, "rb").read() == data:
        return
    pending_bin[dst_rel] = data
    changed.append(dst_rel)


# ---- 1. the files of the core -------------------------------------------------------------------------------------------------------------
copy("coreapp/atarist.cc", "coreapp/cores/atarist.cc")
copy("coreapp/atarist_regs.h", "coreapp/cores/atarist_regs.h")
copy("tests/test_atarist.cc", "tests/coreapp/test_atarist.cc")

# ---- 2. the base: the window-slot record may name the drive's read-only and size registers ------------------------------------------------
rw("coreapp/src/winslot.h",
   "    uint16_t idle_flush_ms, max_dirty_ms; // 1000, 5000\n};",
   "    uint16_t idle_flush_ms, max_dirty_ms; // 1000, 5000\n"
   "    // Optional (0: none, the Amiga): a core that wants the image's read-only flag and size before the mount is announced (the Atari ST's fdc1772 takes the\n"
   "    // geometry from the size). Slot n's registers are ro_reg + n * mount_step (b0: not writable) and size_reg + n * mount_step (32 bit, little endian,\n"
   "    // bytes). Written at every announcement: the mount and win_reannounce.\n"
   "    uint16_t ro_reg, size_reg;\n};",
   "uint16_t ro_reg, size_reg;")
rw("coreapp/src/winslot.cc",
   "void win_reannounce(CoreCtx *c)\n{",
   "// The mount announcement of slot n: the optional read-only flag and size first (WindowMediaSpec::ro_reg, size_reg), then the mount register.\n"
   "static void announce(CoreCtx *c, int n)\n{\n"
   "    const WindowMediaSpec *w = spec_of(c);\n"
   "    const WinSlot &f = engines_of(c)->win.slot[n];\n"
   "    if (w->ro_reg) {\n"
   "        c->io->wr(w->ro_reg + w->mount_step * n, f.writable ? 0 : 1);\n"
   "    }\n"
   "    for (int k = 0; w->size_reg && k < 4; k++) {\n"
   "        c->io->wr(w->size_reg + w->mount_step * n + k, (uint8_t)(f.size >> (8 * k)));\n"
   "    }\n"
   "    c->io->wr(w->mount_reg + w->mount_step * n, 1);\n}\n\n"
   "void win_reannounce(CoreCtx *c)\n{",
   "static void announce(CoreCtx *c, int n)")
rw("coreapp/src/winslot.cc",
   "        if (c->eng->win.slot[n].mounted) {\n            c->io->wr(w->mount_reg + w->mount_step * n, 1);\n",
   "        if (c->eng->win.slot[n].mounted) {\n            announce(c, n);\n",
   "            announce(c, n);\n")
rw("coreapp/src/winslot.cc",
   "    c->io->wr(w->mount_reg + w->mount_step * n, 1);\n    mounts_changed(c, false, n);                   // T180 D2\n    return 0;",
   "    announce(c, n);\n    mounts_changed(c, false, n);                   // T180 D2\n    return 0;",
   "    announce(c, n);\n    mounts_changed")

# ---- 3. the table, the build, the identity check ---------------------------------------------------------------------------------------------
rw("coreapp/cores/cores.h", "extern const CoreDesc amiga1200_desc;\n", "extern const CoreDesc amiga1200_desc;\nextern const CoreDesc atarist_desc;\n", "atarist_desc")
rw("coreapp/src/table.cc", "    &amiga1200_desc,\n", "    &amiga1200_desc,\n    &atarist_desc,\n", "&atarist_desc")
rw("host-app/target/u64ii/riscv/coreapp/Makefile", "\n\t\t\tamiga.cc \\\n", "\n\t\t\tamiga.cc \\\n\t\t\tatarist.cc \\\n", "atarist.cc")
rw("tools/build_coreapp.sh", "c64scpu amiga diag}", "c64scpu amiga atarist diag}", "amiga atarist")
rw("ci/trxapps.sh", "pet amiga ddt_", "pet amiga atarist ddt_", "amiga atarist")
rw("tools/check_core_id.py",
   '         ("cores/neogeo/trx/neo_regs.v", "coreapp/cores/neogeo.cc"),\n',
   '         ("cores/neogeo/trx/neo_regs.v", "coreapp/cores/neogeo.cc"),\n'
   '         ("cores/atarist/rtl/st_regs.v", "coreapp/cores/atarist.cc"),\n',
   "st_regs.v")
rw("tools/check_core_id.py",
   "    if not m:                                           # c128_regs.v: the four bytes are written one by one, `12'h000: q <= \"C\";`\n",
   "    if not m:                                           # st_regs.v (Atari ST): the first word of the page is the four characters, byte 3 first, `10'h000: wq <= {\"T\", \"S\", \"T\", \"A\"};`\n"
   "        w = re.search(r\"10'h000:\\s*wq\\s*<=\\s*\\{\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*\\}\", text)\n"
   "        if w:\n"
   "            return \"\".join(reversed(w.groups()))\n"
   "    if not m:                                           # c128_regs.v: the four bytes are written one by one, `12'h000: q <= \"C\";`\n",
   "st_regs.v (Atari ST)")
rw("tools/check_core_id.py",
   '        print("check_core_id selftest: ok (a swapped id is refused)")',
   '        sw = \'10\\\'h000: wq <= {"%s", "%s", "%s", "%s"};\'\n'
   '        sbad = compare(sw % ("A", "T", "S", "T"), "{ \'A\', \'T\', \'S\', \'T\' },")[0]\n'
   '        sgood = compare(sw % ("T", "S", "T", "A"), "{ \'A\', \'T\', \'S\', \'T\' },")[0]\n'
   '        if sbad or not sgood:\n'
   '            print("check_core_id selftest: FAILED on the concatenation form (swapped accepted %s, right refused %s)" % (sbad, not sgood))\n'
   '            return 1\n'
   '        print("check_core_id selftest: ok (a swapped id is refused)")',
   "concatenation form")

# ---- 4. the tests ---------------------------------------------------------------------------------------------------------------------------
rw("tests/coreapp/cores.txt", "amiga: amiga.cc amiga_keys.h amiga_regs.h\n", "amiga: amiga.cc amiga_keys.h amiga_regs.h\natarist: atarist.cc atarist_regs.h\n", "atarist:")

rs = rd("tests/coreapp/run.sh")
if "test_atarist.cc" not in rs:
    import re as _re
    _m = _re.findall(r"^run ddt test_ddt\.cc [^\n]*\$BASEL\n", rs, _re.M)
    old = _m[0] if len(_m) == 1 else "run ddt test_ddt.cc ddt_novic.cc $BASEL\n"
    if rs.count(old) != 1:
        fatal("tests/coreapp/run.sh: the ddt run line is found %d times" % rs.count(old))
    new = (old +
           "\n# S10: the Atari ST descriptor against the gateware's register block, the start sequence (TOS, IKBD ROM, images, release last), the settings' bytes,\n"
           "# the floppies' read-only/size registers and the dirty log. The controls break the ID, the TOS offset, the release order and the size register.\n"
           "run atarist test_atarist.cc atarist.cc $BASEL\n"
           "control as_id atarist.cc \"s/{ 'A', 'T', 'S', 'T' }/{ 'A', 'T', 'T', 'S' }/\" test_atarist.cc atarist.cc $BASEL\n"
           "control as_tos_off atarist_regs.h 's/#define AS_W_TOS        0x400000u/#define AS_W_TOS        0x440000u/' test_atarist.cc atarist.cc $BASEL\n"
           "control as_release atarist.cc 's/    c->io->wr(AS_CTRL, 0);//' test_atarist.cc atarist.cc $BASEL\n"
           "control as_tos192 atarist.cc 's/tos_loaded_size(c) == AS_TOS192_BYTES ? AS_MISC_TOS192 : 0/0/' test_atarist.cc atarist.cc $BASEL\n"
           "control as_size atarist.cc 's/AS_DLOG_POP, 1000, 5000, AS_FLOPPY_RO, AS_FLOPPY_SIZE,/AS_DLOG_POP, 1000, 5000, AS_FLOPPY_RO, 0,/' test_atarist.cc atarist.cc $BASEL\n")
    wr("tests/coreapp/run.sh", rs.replace(old, new))

# the units that link the whole core table: after `table.cc` (uicover, keywalk, cut), after `vc20.cc` where desc_check.cc is listed (desc, DESCS, DESCL)
rs = rd("tests/coreapp/run.sh").split("\n")
out, n_t, n_d = [], 0, 0
for line in rs:
    tok = line.replace('"', " ").replace("=", " = ").split()
    if "atarist.cc" in tok or line.lstrip().startswith("#") or "amiga.cc" not in tok:
        out.append(line)
        continue
    if "table.cc" in tok:
        line = re.sub(r"(?<=\s)table\.cc(?=\s)", "table.cc atarist.cc", line, count=1)
        n_t += 1
    elif "desc_check.cc" in tok and "vc20.cc" in tok:
        line = re.sub(r"(?<=\s)vc20\.cc(?=\s)", "vc20.cc atarist.cc", line, count=1)
        n_d += 1
    out.append(line)
if n_t or n_d:
    wr("tests/coreapp/run.sh", "\n".join(out))
    print("run.sh: atarist.cc added after table.cc in %d lines and after vc20.cc in %d lines (guide: uicover/keywalk/cut and desc/DESCS/DESCL)" % (n_t, n_d))
else:
    ts = rd("tests/coreapp/run.sh")
    have = len([1 for l in ts.split("\n") if "atarist.cc" in l.split() and "amiga.cc" in l.split()])
    if have != 6:
        fatal("tests/coreapp/run.sh: %d unit lists name atarist.cc, expected 6 (3 after table.cc, 3 after vc20.cc)" % have)

_td = rd("tests/coreapp/test_desc.cc")
if "&atarist_desc" not in _td:
    _i = _td.find("core_table[]")
    _j = _td.find("&amiga1200_desc,", _i) if _i >= 0 else -1
    if _j < 0 or _j - _i > 1500:
        fatal("tests/coreapp/test_desc.cc: no `&amiga1200_desc,` in core_table[]")
    _j += len("&amiga1200_desc,")
    wr("tests/coreapp/test_desc.cc", _td[:_j] + " &atarist_desc," + _td[_j:])
rw("tests/coreapp/test_desc.cc", '    golden(&amiga1200_desc, "amiga1200");\n', '    golden(&amiga1200_desc, "amiga1200");\n    golden(&atarist_desc, "atarist");\n', 'golden(&atarist_desc')

# the ROM table of the host app: the generator's lines for this core (after the Amiga 1200's, the table's order); tests/coreapp run.sh `romreq` compares it
rw("host-app/software/hostapp/romreq_table.inc",
   '    { "Amiga 1200 (AGA, 68020)", "amiga", "Kickstart", ".rom", { 262144, 524288, 0 }, 5, 0 },\n',
   '    { "Amiga 1200 (AGA, 68020)", "amiga", "Kickstart", ".rom", { 262144, 524288, 0 }, 5, 0 },\n'
   '    { "Atari ST/STe (MegaST, 68000)", "atarist", "IKBD ROM", "ikbd.rom|ikbd.bin|hd6301v1st.img|hd6301v1_st.img|ikbd.img", { 4096, 0, 0 }, 1, 0 },\n'
   '    { "Atari ST/STe (MegaST, 68000)", "atarist", "TOS", ".img", { 196608, 262144, 0 }, 5, 0 },\n',
   '"atarist"')

for rel, text in pending.items():
    with open(os.path.join(root, rel), "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
for rel, data in pending_bin.items():
    with open(os.path.join(root, rel), "wb") as f:
        f.write(data)
files = sorted(set(changed))
print("S10 register: %s" % ("%d files changed: %s" % (len(files), " ".join(files)) if files else "nothing to do (already registered)"))
