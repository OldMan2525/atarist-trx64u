#!/usr/bin/env python3
"""S20: makes the whole core folder cores/atarist in a TRX64U-MultiCore v0.3.10 checkout, in one step and from nothing but git objects:
    python3 -I tools/gen_tree.py <TRX checkout (has the tag v0.3.7)> <MegaST checkout> [--write-sums | --check]
  this work repo   rtl/*.v, patches, trx/mono, upstream/app
  MegaST 6ad2928   the vendored sources (scripts/s1_files.txt), taken out of that commit whatever is checked out; never the IKBD firmware
  TRX tag v0.3.7   the Amiga 1200's host copy, its A/V pins and the Amiga's layer 2 (neither core is in 0.3.8 or later)
Always compares the result with upstream/tree.sha256 (the tree the benches ran on); --write-sums writes that file instead. The destination is rebuilt every time."""
import hashlib, io, os, re, shutil, subprocess, sys, tarfile, tempfile
W = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
args = [a for a in sys.argv[1:] if not a.startswith("--")]
if len(args) != 2:
    sys.exit(__doc__)
trx, mega = map(os.path.abspath, args)
MC, TAG = "6ad2928967a7c5349135927428ba2a7176c89cdd", "v0.3.7"
D = os.path.join(trx, "cores/atarist")
def die(m): sys.exit("gen_tree: STOP: " + m)
def git(repo, *a):
    r = subprocess.run(["git", "-C", repo] + list(a), capture_output=True)
    if r.returncode: die("git %s in %s: %s" % (" ".join(a)[:80], repo, r.stderr.decode()[:200].strip()))
    return r.stdout
def py(tool, *a): 
    r = subprocess.run([sys.executable, "-I", os.path.join(W, "tools", tool)] + list(a), capture_output=True)
    if r.returncode: die("%s: %s" % (tool, r.stderr.decode()[-300:]))
    return r.stdout
if not os.path.isfile(os.path.join(trx, "host/bootrom_core_pkg.vhd")): die("%s is no MultiCore checkout" % trx)
ver = re.search(r'(?m)^version = "([^"]+)"', open(os.path.join(trx, "bundle.toml")).read()).group(1)
if ver != "0.3.10": die("the checkout is MultiCore %s, not 0.3.10" % ver)
shutil.rmtree(D, ignore_errors=True)
os.makedirs(D + "/rtl/src"); os.makedirs(D + "/mono")
# MegaST
files = [l.strip() for l in open(W + "/scripts/s1_files.txt") if l.strip() and l[0] != "#"]
if any(re.search(r"ikbd\.(mem|hex|rom)$|\.asm$", f, re.I) for f in files): die("the IKBD firmware is in s1_files.txt")
sums = []
for f in files:
    b = git(mega, "show", "%s:CORE/%s" % (MC, f)); p = os.path.join(D, "rtl/src", f)
    os.makedirs(os.path.dirname(p), exist_ok=True); open(p, "wb").write(b); sums.append("%s  %s" % (hashlib.sha256(b).hexdigest(), f))
lic = [n for n in git(mega, "ls-tree", "--name-only", MC).decode().split() if n.startswith("LICENSE")]
for n in lic: open(D + "/rtl/LICENSE-MegaST" + n[7:], "wb").write(git(mega, "show", "%s:%s" % (MC, n)))
n = open(W + "/scripts/s1_vendor.sh").read(); n = n[n.index("NOTICE_EOF\n") + 11:]; n = n[:n.index("\nNOTICE_EOF")] + "\n"
n = n.replace("$MEGAST_COMMIT", MC + "\n  From       https://github.com/freemchr/MegaST").replace("$ATARIST_MISTER_COMMIT", "426ef87").replace("$sums", "\n".join(sums))
open(D + "/rtl/NOTICE", "w").write(n)
open(D + "/rtl/megast-trx.patch", "wb").write(py("s9_fold.py", W))
# our RTL; layer 2 from the Amiga's of the tag
own = re.search(r'(?m)^OWN="([^"]+)"', open(W + "/scripts/s9.sh").read()).group(1).split()
for f in own:
    if f != "layer2_atarist": shutil.copyfile("%s/rtl/%s.v" % (W, f), "%s/rtl/%s.v" % (D, f))
with tempfile.TemporaryDirectory() as t:
    tarfile.open(fileobj=io.BytesIO(git(trx, "archive", TAG, "cores/amiga1200/mono", "cores/amiga/layer2_amiga.v"))).extractall(t)
    open(D + "/rtl/layer2_atarist.v", "wb").write(py("mk_layer2.py", t + "/cores/amiga/layer2_amiga.v"))
    for f in ("build.sh", "build_mono.tcl", "core.toml", "mk_st_src.py", "st_timing.xdc"): shutil.copy(W + "/trx/mono/" + f, D + "/mono/" + f)
    shutil.copyfile(t + "/cores/amiga1200/mono/avid_pins.xdc", D + "/mono/avid_pins.xdc")
    py("mk_host.py", trx, t + "/cores/amiga1200/mono/host")
shutil.copytree(W + "/upstream/app", D + "/app")
if os.path.isdir(W + "/upstream/logo"): shutil.copytree(W + "/upstream/logo", D + "/logo")
# the sums of the whole folder
got = {}
for dp, dn, fn in os.walk(D):
    dn[:] = [x for x in dn if x != "__pycache__"]
    for f in fn:
        p = os.path.join(dp, f); got[os.path.relpath(p, D)] = hashlib.sha256(open(p, "rb").read()).hexdigest()
S = W + "/upstream/tree.sha256"
if "--write-sums" in sys.argv:
    open(S, "w").write("".join("%s  %s\n" % (got[k], k) for k in sorted(got))); print("gen_tree: %d files, sums written" % len(got)); sys.exit()
want = {l[66:].rstrip("\n"): l[:64] for l in open(S)}
bad = sorted(k for k in set(got) | set(want) if got.get(k) != want.get(k))
if bad: die("%d files are not those the benches ran on: %s" % (len(bad), ", ".join(bad[:6])))
print("gen_tree: cores/atarist written, %d files, all as tested" % len(got))
