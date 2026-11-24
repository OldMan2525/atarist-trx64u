#!/usr/bin/env bash
# S12 Feature board tests of the Atari ST core. Lives in the work repo; works on the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
# It reuses s11.sh for prep / patchtest / build / artifact / stick (same tree, same build_core.sh lane) and adds its own commit.
#   bash ~/atarist-sim/scripts/s12.sh prep       s11.sh prep (copies rtl/*.v into the TRX tree, checks) + the S12 crop defaults must be in the TRX copy
#   bash ~/atarist-sim/scripts/s12.sh commit     one commit "S12: ..." in the TRX tree (idempotent; message in $MSG or the default)
#   bash ~/atarist-sim/scripts/s12.sh patchtest  = s11.sh patchtest
#   bash ~/atarist-sim/scripts/s12.sh build      = s11.sh build (preflight + build_core.sh atarist, ~35 min: run it in tmux)
#   bash ~/atarist-sim/scripts/s12.sh artifact   the new .cor: name, size, sha256, the WNS of this build (negative = FATAL, goes to Opus)
#   bash ~/atarist-sim/scripts/s12.sh stick      the copy list for the USB stick
#   bash ~/atarist-sim/scripts/s12.sh regs       the crop defaults in the work repo and in the TRX tree, side by side
# Idempotent. Never puts a ROM, .mem, image or frame into any repo.
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-sim}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BR=atarist-core
D=cores/atarist
fatal() { echo "FATAL: $*"; exit 1; }
S11="$PLAN/scripts/s11.sh"
[ -f "$S11" ] || fatal "$S11 missing (git -C $PLAN pull)"

crop_of() { grep -E "x0_col = |y0_col = " "$1" | sed -E "s/.*(x0_col|y0_col) = [0-9]*'d([0-9]+).*/\1=\2/" | tr '\n' ' '; }

stage_regs() {
  echo "work repo: $(crop_of "$PLAN/rtl/st_regs.v")"
  [ -f "$TRX/$D/rtl/st_regs.v" ] && echo "TRX tree : $(crop_of "$TRX/$D/rtl/st_regs.v")" || echo "TRX tree : no $D/rtl/st_regs.v"
}

stage_prep() {
  bash "$S11" prep
  local a b
  a=$(crop_of "$PLAN/rtl/st_regs.v"); b=$(crop_of "$TRX/$D/rtl/st_regs.v")
  [ "$a" = "$b" ] || fatal "crop defaults differ: work repo [$a] vs TRX tree [$b] (git -C $PLAN pull, then prep again)"
  echo "prep S12: crop defaults in the TRX tree: $b: OK"
}

stage_commit() {
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  cd "$TRX"
  local n; n=$(git status --short | grep -v " $D" | wc -l || true)
  [ "$n" = 0 ] || { git status --short | grep -v " $D" | head -5; fatal "changes outside $D: remove them (clockInfo.txt and tight_setup_hold_pins.txt in host/ come from s9.sh clk/paths)"; }
  git add "$D"
  if git diff --cached --quiet; then echo "commit: nothing to commit ($(git log --oneline -1))"; return 0; fi
  local msg="${MSG:-S12: overlay pages A-D (stall counters on screen), X0_COL 56 (st_core.v, st_regs.v)}"
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name)}" commit --quiet \
    -m "$msg" \
    -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNki636dKxK7p1D5qcTd"
  echo "commit: $(git log --oneline -1)"
  [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "tree not clean after the commit (build_core.sh refuses untracked files)"; }
}

case "${1:-}" in
  prep) stage_prep;;
  commit) stage_commit;;
  patchtest) bash "$S11" patchtest;;
  build) bash "$S11" build;;
  artifact) bash "$S11" artifact;;
  stick) bash "$S11" stick;;
  regs) stage_regs;;
  *) sed -n '2,12p' "$0"; exit 2;;
esac
