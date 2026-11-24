#!/usr/bin/env python3
"""S11: the patched copy of the vendored MegaST sources, made without `patch` (the vivado-env image has python3, not patch).

    mk_st_src.py <rtl-dir> <out-dir> [--no-readmem]

<rtl-dir> = cores/atarist/rtl (src/ + megast-trx.patch). Copies src/ to <out-dir>, applies megast-trx.patch (unified diff, `patch -p2`
semantics: two leading path components stripped; exact context only, a hunk may sit at another line than it says), then points the
fx68k `$readmemb("microrom.mem")` / nanorom paths at <out-dir> (what cores/atarist/mono/build.sh does with sed; --no-readmem leaves them,
to compare with a `patch -p2` copy). Prints one status line; any problem is `FATAL:` on stderr and exit 1.
Used by build_mono.tcl when TRX_ST_SRC is not set (a build started by build_core.sh / ci/bitstream_mono.sh instead of mono/build.sh).
"""
import os, re, shutil, sys


def die(msg):
    sys.stderr.write("FATAL: %s\n" % msg)
    sys.exit(1)


def parse(patch_bytes):
    """-> list of (path, [hunk]) in file order; hunk = (old_start, old_lines, new_lines); lines without EOL."""
    lines = patch_bytes.split(b"\n")
    out, i = [], 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith(b"--- ") and i + 1 < len(lines) and lines[i + 1].startswith(b"+++ "):
            new = lines[i + 1][4:].split(b"\t")[0].decode()
            parts = new.split("/")
            if len(parts) < 3:
                die("path with fewer than 3 components: %s" % new)
            path = "/".join(parts[2:])
            hunks, i = [], i + 2
            while i < len(lines) and lines[i].startswith(b"@@"):
                m = re.match(rb"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", lines[i])
                if not m:
                    die("bad hunk header: %r" % lines[i])
                os_, oc = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
                nc = int(m.group(4) if m.group(4) is not None else 1)
                old, new_l, i = [], [], i + 1
                while (len(old) < oc or len(new_l) < nc) and i < len(lines):
                    t = lines[i]
                    if t.startswith(b"\\"):
                        i += 1; continue
                    tag, body = t[:1], t[1:]
                    if tag == b" ": old.append(body); new_l.append(body)
                    elif tag == b"-": old.append(body)
                    elif tag == b"+": new_l.append(body)
                    elif t == b"": old.append(b""); new_l.append(b"")      # an empty context line whose blank was stripped
                    else: die("bad hunk line in %s: %r" % (path, t[:60]))
                    i += 1
                while i < len(lines) and lines[i].startswith(b"\\"): i += 1
                if len(old) != oc or len(new_l) != nc:
                    die("hunk of %s is short (%d/%d old, %d/%d new)" % (path, len(old), oc, len(new_l), nc))
                hunks.append((os_, old, new_l))
            out.append((path, hunks))
        else:
            i += 1
    return out


def apply_hunks(path, data, hunks):
    eol = b"\r\n" if data.count(b"\r\n") > data.count(b"\n") / 2 else b"\n"
    src = data.split(b"\n")
    trail = src[-1] == b""
    if trail: src = src[:-1]
    key = [s.rstrip(b"\r") for s in src]
    shift = 0
    for n, (start, old, new_l) in enumerate(hunks, 1):
        want = start - 1 + shift if old else start + shift
        pos = None
        for d in range(0, len(key) + 1):
            for p in ((want + d), (want - d)):
                if 0 <= p <= len(key) - len(old) and key[p:p + len(old)] == old:
                    pos = p; break
            if pos is not None: break
        if pos is None:
            die("%s: hunk %d (old line %d) does not match" % (path, n, start))
        src[pos:pos + len(old)] = [x + (b"\r" if eol == b"\r\n" else b"") for x in new_l]
        key[pos:pos + len(old)] = new_l
        shift += pos - want + len(new_l) - len(old)
    return eol.join(src) + (eol if trail else b"")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    readmem = "--no-readmem" not in sys.argv
    if len(args) != 2: die("usage: mk_st_src.py <rtl-dir> <out-dir> [--no-readmem]")
    rtl, out = args
    src, pf = os.path.join(rtl, "src"), os.path.join(rtl, "megast-trx.patch")
    if not os.path.isdir(src) or not os.path.isfile(pf): die("%s or %s missing" % (src, pf))
    if os.path.exists(out): shutil.rmtree(out)
    shutil.copytree(src, out, symlinks=True)
    n = 0
    for path, hunks in parse(open(pf, "rb").read()):
        f = os.path.join(out, path)
        if not os.path.isfile(f): die("patch names %s, not in %s" % (path, src))
        new_data = apply_hunks(path, open(f, "rb").read(), hunks)
        open(f, "wb").write(new_data); n += len(hunks)
    nr = 0
    if readmem:
        pat = re.compile(rb'(\$readmem[bh] *\( *")((microrom|nanorom)\.mem")')
        fx = os.path.join(os.path.abspath(out), "AtariST_MiSTer/rtl/fx68k").encode()
        for dp, _, fs in os.walk(out):
            for fn in fs:
                if fn.endswith((".v", ".sv")):
                    p = os.path.join(dp, fn); d = open(p, "rb").read(); d2, k = pat.subn(lambda m: m.group(1) + fx + b"/" + m.group(2), d)
                    if k: open(p, "wb").write(d2); nr += k
        if nr == 0: die("no $readmem of microrom/nanorom found to redirect")
    bad = [os.path.join(dp, fn) for dp, _, fs in os.walk(out) for fn in fs if fn.endswith((".orig", ".rej"))]
    if bad: die("leftover %s" % bad[0])
    print("%d hunks applied, %d readmem paths -> %s" % (n, nr, out))


main()
