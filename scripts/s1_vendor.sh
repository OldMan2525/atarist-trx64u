#!/usr/bin/env bash
# S1 for the Atari ST port: branch + vendor MegaST sources into the TRX tree. Lives in the work repo, not in the TRX repo.
#   bash ~/atarist-plan/scripts/s1_vendor.sh vendor    branch atarist-core from upstream/main, copy the files of
#                                                      scripts/s1_files.txt, write NOTICE, fold the RTL patch
#   bash ~/atarist-plan/scripts/s1_vendor.sh check     the three S1 checks (status, IKBD firmware, sha256)
#   bash ~/atarist-plan/scripts/s1_vendor.sh commit    one commit "S1: vendor MegaST sources" (after check is OK)
# Idempotent: vendor rewrites cores/atarist/rtl/src and NOTICE from scratch. MegaST is only read.
# Overrides (tests): MEGAST=<MegaST checkout> TRX=<TRX64U-MultiCore checkout> NO_FETCH=1 SKIP_COMMIT_CHECK=1
set -euo pipefail
PLAN=$(dirname "$(dirname "$(readlink -f "$0")")")
MEGAST=${MEGAST:-$HOME/MegaST}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BRANCH=atarist-core
MEGAST_COMMIT=6ad2928967a7c5349135927428ba2a7176c89cdd
ATARIST_MISTER_COMMIT=426ef87
D=cores/atarist/rtl
fatal() { echo "FATAL: $*"; exit 1; }
LIST=$(grep -v -e '^#' -e '^$' "$PLAN/scripts/s1_files.txt")

stage_vendor() {
  [ -d "$MEGAST/CORE" ] || fatal "$MEGAST/CORE missing"
  [ -d "$TRX/.git" ] || fatal "$TRX is not a git checkout"
  local head; head=$(git -C "$MEGAST" rev-parse HEAD 2>/dev/null || echo none)
  [ "$head" = "$MEGAST_COMMIT" ] || [ "${SKIP_COMMIT_CHECK:-0}" = 1 ] || fatal "MegaST is at $head, expected $MEGAST_COMMIT"
  local f; for f in $LIST; do [ -f "$MEGAST/CORE/$f" ] || fatal "missing in MegaST: CORE/$f"; done
  cd "$TRX"
  if ! git remote | grep -qx upstream; then
    git remote add upstream https://github.com/Jondalar/TRX64U-MultiCore; echo "vendor: remote upstream added"
  fi
  [ "${NO_FETCH:-0}" = 1 ] || git fetch --quiet upstream
  if git rev-parse --verify -q "$BRANCH" >/dev/null; then
    git checkout --quiet "$BRANCH"; echo "vendor: branch $BRANCH exists, checked out"
  else
    [ -z "$(git status --porcelain)" ] || fatal "TRX tree not clean: commit or stash first"
    git checkout --quiet -b "$BRANCH" upstream/main; echo "vendor: branch $BRANCH created from upstream/main $(git rev-parse --short HEAD)"
  fi
  rm -rf "$D/src"; mkdir -p "$D/src"
  for f in $LIST; do mkdir -p "$D/src/$(dirname "$f")"; cp -p "$MEGAST/CORE/$f" "$D/src/$f"; done
  # sha256 of every pristine file, relative to rtl/src
  local sums; sums=$(cd "$D/src" && for f in $LIST; do sha256sum "$f"; done)
  # licence text of MegaST itself, if the checkout has one
  rm -f "$D"/LICENSE-MegaST*
  local l; for l in "$MEGAST"/LICENSE*; do [ -f "$l" ] && cp -p "$l" "$D/LICENSE-MegaST${l##*LICENSE}"; done || true
  cat > "$D/NOTICE" <<NOTICE_EOF
Atari ST core (cores/atarist): third-party gateware. No TOS, EmuTOS, IKBD firmware, floppy or disk image is in this repository.
Rights holders who see a problem with any part listed here: please contact us, and we remove the part concerned.

MegaST - the MEGA65 Atari ST / Falcon core, source of rtl/src
  Commit     $MEGAST_COMMIT
  Licence    GNU General Public License, version 3 (stated in the project; see LICENSE-MegaST* here if present)
  Taken      the files listed below, unchanged, under rtl/src/ with the upstream layout (verilog/, AtariST_MiSTer/rtl/,
             vhdl/floppy/wf1772ip/). Our changes to them are one patch, rtl/megast-trx.patch (apply in rtl/src with patch -p2).

AtariST_MiSTer - the MiSTer Atari ST core inside MegaST (AtariST_MiSTer/rtl/)
  Commit     $ATARIST_MISTER_COMMIT (as noted in PLAN.md)
  Licence    GNU General Public License, version 2 or (at your option) any later version

fx68k - the 68000 (AtariST_MiSTer/rtl/fx68k/), by Jorge Cwik
  Licence    its own LICENSE, copied unchanged next to the sources: rtl/src/AtariST_MiSTer/rtl/fx68k/LICENSE
  Microcode  microrom.mem and nanorom.mem are part of fx68k and are vendored with it.

Not taken, on purpose: ikbd.mem, ikbd.hex, IKBD.ROM and IKBD.ASM (the IKBD firmware: it is loaded from the stick), *.qip,
the Falcon files, sim/, everything else of MegaST.

sha256 of every pristine file (sha256sum -c format, relative to rtl/src; "bash scripts/s1_vendor.sh check" verifies them):
$sums
NOTICE_EOF
  # fold the RTL part of the S2 patch: only hunks for files below verilog/ or AtariST_MiSTer/ (sim files stay in the work repo)
  python3 -I - "$PLAN/patches/megast-s2.patch" "$D/megast-trx.patch" <<'PY_EOF'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
blocks = re.split(r'(?m)^(?=diff -ruN )', open(src).read())
keep = [b for b in blocks if re.match(r'diff -ruN \S+/CORE/(verilog|AtariST_MiSTer)/', b)]
if not keep: sys.exit("FATAL: no RTL hunk in the patch")
open(dst, 'w').write(''.join(keep))
print("vendor: megast-trx.patch has %d file(s)" % len(keep))
PY_EOF
  # the folded patch must apply to the pristine sources, and only the sources
  local t; t=$(mktemp -d); cp -a "$D/src/." "$t/"
  ( cd "$t" && patch -p2 --dry-run --quiet < "$TRX/$D/megast-trx.patch" ) || { rm -rf "$t"; fatal "megast-trx.patch does not apply to rtl/src"; }
  rm -rf "$t"
  echo "vendor: $(echo "$LIST" | wc -l) files copied, NOTICE and megast-trx.patch written"
}

stage_check() {
  cd "$TRX"
  local bad=0 n
  n=$(git status --short | grep -v cores/atarist || true)
  if [ -z "$n" ]; then echo "check 1: status outside cores/atarist empty: OK"; else echo "check 1: FAIL"; echo "$n" | head; bad=1; fi
  n=$(find cores/atarist \( -iname 'ikbd*.mem' -o -iname 'ikbd*.hex' -o -iname 'ikbd*.rom' -o -iname 'ikbd*.asm' \) -o -iname 'IKBD.ROM' | head)
  if [ -z "$n" ]; then echo "check 2: no IKBD firmware file: OK"; else echo "check 2: FAIL"; echo "$n"; bad=1; fi
  if (cd "$D/src" && grep -E '^[0-9a-f]{64}  ' ../NOTICE | sha256sum -c --quiet - ) ; then
    echo "check 3: sha256 of $(grep -cE '^[0-9a-f]{64}  ' "$D/NOTICE") files match NOTICE: OK"
  else echo "check 3: FAIL"; bad=1; fi
  n=$(cd "$D/src" && find . -type f | sed 's|^\./||' | sort | comm -3 - <(echo "$LIST" | sort) || true)
  if [ -z "$n" ]; then echo "check 4: tree = file list: OK"; else echo "check 4: FAIL"; echo "$n" | head; bad=1; fi
  n=$(git ls-files --others --ignored --exclude-standard cores/atarist | head)
  if [ -z "$n" ]; then echo "check 5: nothing ignored by .gitignore: OK"; else echo "check 5: NOTE, ignored by .gitignore, commit force-adds them:"; echo "$n"; fi
  [ "$bad" = 0 ] || fatal "check failed"
}

stage_commit() {
  stage_check
  cd "$TRX"
  git add -f cores/atarist
  git diff --cached --quiet && fatal "nothing to commit"
  git commit --quiet -m "S1: vendor MegaST sources for the Atari ST core" && git log --oneline -1
}

case "${1:-}" in
  vendor) stage_vendor ;;
  check)  stage_check ;;
  commit) stage_commit ;;
  *) echo "usage: s1_vendor.sh vendor|check|commit"; exit 2 ;;
esac
