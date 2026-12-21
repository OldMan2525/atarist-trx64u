#!/usr/bin/env bash
# S10 App registration for the Atari ST core. Lives in the work repo; works on the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
#   bash ~/atarist-plan/scripts/s10.sh clonetest   the registration on a fresh shallow clone of the public TRX tree (+ the S9 gateware files of the
#                                                  TRX tree), twice (the second run must change nothing), check_core_id, CA_GROUP=atarist (about 1-2 min)
#   bash ~/atarist-plan/scripts/s10.sh register    the same registration in ~/TRX64U-MultiCore (clean tree required), then check_core_id
#   bash ~/atarist-plan/scripts/s10.sh test        CA_GROUP=atarist tests/coreapp/run.sh in the TRX tree
#   bash ~/atarist-plan/scripts/s10.sh golden      UPDATE_GOLDEN=1 for the groups that write goldens (menu_atarist.txt, ids.txt, keywalk.txt): read the diff
#   bash ~/atarist-plan/scripts/s10.sh full        the whole tests/coreapp/run.sh once, without UPDATE_GOLDEN (35-40 min: run it in tmux)
#   bash ~/atarist-plan/scripts/s10.sh commit      one commit "S10: ..." in the TRX tree (after test and full are green)
# Idempotent: register / clonetest can be run again; every edit of scripts/s10_register.py is matched exactly once and skipped when it is already there.
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BR=atarist-core
CLONE=${CLONE:-$HOME/s10_clone}
OUT=$PLAN/s10_out
PUBLIC=${PUBLIC:-https://github.com/Jondalar/TRX64U-MultiCore}
REG="$PLAN/scripts/s10_register.py"
fatal() { echo "FATAL: $*"; exit 1; }
mkdir -p "$OUT"
# the files the registration may change (git status --porcelain paths)
REGPAT=' (ci/trxapps.sh|coreapp/|host-app/software/hostapp/romreq_table.inc|host-app/target/u64ii/riscv/coreapp/Makefile|tests/coreapp/|tools/(build_coreapp.sh|check_core_id.py))'

need_tools() {
  command -v c++ >/dev/null || fatal "no C++ compiler: sudo apt install -y build-essential"
  command -v python3 >/dev/null || fatal "no python3"
  command -v git >/dev/null || fatal "no git"
  [ -f "$REG" ] && [ -f "$PLAN/coreapp/atarist.cc" ] && [ -f "$PLAN/tests/test_atarist.cc" ] || fatal "work repo files missing: git -C $PLAN pull"
}

# a hash of everything the registration may have changed: tracked diffs and untracked files
tree_hash() { ( cd "$1" && { git diff; git ls-files -o --exclude-standard | sort | xargs -r sha256sum; } | sha256sum | cut -c1-16 ); }

stage_clonetest() {
  need_tools
  [ -f "$TRX/cores/atarist/rtl/st_regs.v" ] || fatal "$TRX/cores/atarist/rtl/st_regs.v missing: S9 is not in the TRX tree (s9.sh prep)"
  rm -rf "$CLONE"
  git clone --quiet --depth 1 "$PUBLIC" "$CLONE" || fatal "clone of $PUBLIC failed"
  cd "$CLONE"
  echo "clonetest: public tree at $(git rev-parse --short HEAD) (TRX tree branch $BR is at $(git -C "$TRX" rev-parse --short HEAD), based on $(git -C "$TRX" merge-base HEAD upstream/main 2>/dev/null | cut -c1-8 || echo '?'))"
  # the S9 files the descriptor test reads (what the TRX tree has after s9.sh prep)
  mkdir -p cores/atarist/rtl cores/atarist/mono
  cp -p "$TRX"/cores/atarist/rtl/st_regs.v "$TRX"/cores/atarist/rtl/st_mem.v "$TRX"/cores/atarist/rtl/ikbd_rom_ld.v "$TRX"/cores/atarist/rtl/st_fdd.v cores/atarist/rtl/
  cp -p "$TRX/cores/atarist/mono/core.toml" cores/atarist/mono/core.toml
  python3 -I "$REG" "$CLONE" "$PLAN" | tail -2
  local h1 h2; h1=$(tree_hash "$CLONE")
  python3 -I "$REG" "$CLONE" "$PLAN" | tail -1
  h2=$(tree_hash "$CLONE")
  [ "$h1" = "$h2" ] || fatal "the second registration changed the tree ($h1 -> $h2): not idempotent"
  echo "clonetest 1: registered twice, the second run changed nothing (tree $h1): OK"
  python3 -I tools/check_core_id.py selftest | tail -1
  python3 -I tools/check_core_id.py | grep -i atarist | grep -q MISMATCH && fatal "check_core_id: ATST mismatch"
  python3 -I tools/check_core_id.py | grep -i atarist
  echo "clonetest 2: check_core_id OK"
  CA_GROUP=atarist bash tests/coreapp/run.sh > "$OUT/clonetest.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|fails|stale" "$OUT/clonetest.log" | head -20; fatal "CA_GROUP=atarist failed in the clone (log $OUT/clonetest.log)"; }
  grep -E "^test_atarist|^test atarist|^control as_|^tests/coreapp" "$OUT/clonetest.log"
  echo "clonetest 3: CA_GROUP=atarist green in the clone: OK"
}

stage_register() {
  need_tools
  cd "$TRX"
  [ "$(git branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  rm -f host/clockInfo.txt host/tight_setup_hold_pins.txt
  local extra; extra=$(git status --porcelain | grep -v -E "$REGPAT" || true)
  [ -z "$extra" ] || { echo "$extra" | head -20; fatal "TRX tree is not clean (commit or stash the above)"; }
  [ -z "$(git status --porcelain)" ] || echo "register: the tree holds only an earlier registration: carrying on (idempotent)"
  python3 -I "$REG" "$TRX" "$PLAN"
  git status --short | head -30
  python3 -I tools/check_core_id.py selftest | tail -1
  python3 -I tools/check_core_id.py | grep -i atarist
  echo "register: OK (tools/d24_ledger.txt is NOT touched: check_d24.py will want ledger lines or an exception from Alex for coreapp/cores/atarist*)"
}

stage_test() {
  need_tools
  cd "$TRX"
  CA_GROUP=atarist bash tests/coreapp/run.sh > "$OUT/test.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|stale" "$OUT/test.log" | head -20; fatal "CA_GROUP=atarist failed (log $OUT/test.log)"; }
  grep -E "^test_atarist|^test atarist|^control as_|^tests/coreapp" "$OUT/test.log"
  echo "test: CA_GROUP=atarist green: OK"
}

stage_golden() {
  need_tools
  cd "$TRX"
  local g
  for g in cross shared; do
    UPDATE_GOLDEN=1 CA_GROUP=$g bash tests/coreapp/run.sh > "$OUT/golden_$g.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|stale" "$OUT/golden_$g.log" | head -20; fatal "UPDATE_GOLDEN=1 CA_GROUP=$g failed (log $OUT/golden_$g.log)"; }
    echo "golden: group $g: $(grep -E '^tests/coreapp' "$OUT/golden_$g.log" | tail -1)"
  done
  git status --short tests/coreapp/golden host-app/software/hostapp
  git diff --stat tests/coreapp/golden | tail -5
  echo "golden: read the diff above: only menu_atarist.txt (new), ids.txt and keywalk.txt (the new core's lines) may change"
}

stage_full() {
  need_tools
  cd "$TRX"
  local t0=$SECONDS
  bash tests/coreapp/run.sh > "$OUT/full.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|stale" "$OUT/full.log" | head -20; fatal "the full run failed (log $OUT/full.log)"; }
  grep -E "^tests/coreapp|^units" "$OUT/full.log" | tail -3
  echo "full: green in $((SECONDS - t0)) s: OK"
}

stage_commit() {
  cd "$TRX"
  [ "$(git branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  rm -f host/clockInfo.txt host/tight_setup_hold_pins.txt
  local extra; extra=$(git status --porcelain | grep -v -E "$REGPAT" || true)
  [ -z "$extra" ] || { echo "$extra"; fatal "files outside the registration are changed"; }
  [ -n "$(git status --porcelain)" ] || fatal "nothing to commit (run register first)"
  git ls-files -m -o --exclude-standard | grep -q 'd24_ledger' && fatal "tools/d24_ledger.txt is touched: not ours"
  git add ci/trxapps.sh coreapp tests/coreapp tools/build_coreapp.sh tools/check_core_id.py host-app/software/hostapp/romreq_table.inc host-app/target/u64ii/riscv/coreapp/Makefile
  git commit --quiet -F - <<'MSG'
S10: Atari ST application registration

coreapp/cores/atarist.cc + atarist_regs.h (the 0.2.0 way): TOS as a rom_set (192/256 KB at window offset 4 MB), the IKBD ROM (4 KB at 0x460000),
DF0/DF1 window slots (0x700000, +1 MiB) with the read-only flag and size written before the mount and at every hold (new optional ro_reg/size_reg in
WindowMediaSpec, zero for the Amiga), the dirty-log write-back, the Amiga's mouse record, the settings and the tasks. Registered in cores.h, table.cc, the
app Makefile, BLUEPRINT_CORES (both), check_core_id.py, the test harness, romreq_table.inc and the goldens. tools/d24_ledger.txt is not touched.

Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNkiej7btMaQkkgXZLHD
MSG
  git log --oneline -1
  git status --short | head -5
  echo "commit: OK"
}

case "${1:-}" in
  clonetest) stage_clonetest ;;
  register) stage_register ;;
  test) stage_test ;;
  golden) stage_golden ;;
  full) stage_full ;;
  commit) stage_commit ;;
  *) echo "usage: s10.sh clonetest|register|test|golden|full|commit"; exit 1 ;;
esac
