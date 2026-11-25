#!/usr/bin/env bash
# S12 Feature board tests of the Atari ST core. Lives in the work repo; works on the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
# It reuses s11.sh for prep / patchtest / build / artifact / stick (same tree, same build_core.sh lane) and adds its own commit.
#   bash ~/atarist-sim/scripts/s12.sh prep       s11.sh prep (copies rtl/*.v into the TRX tree, checks) + the S12 crop defaults must be in the TRX copy
#   bash ~/atarist-sim/scripts/s12.sh app        copies coreapp/atarist.cc into the TRX tree (the hotkey spec) and runs CA_GROUP=atarist (1-2 min)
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

stage_app() {
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  [ -f "$PLAN/coreapp/atarist.cc" ] || fatal "work repo coreapp/atarist.cc missing (git -C $PLAN pull)"
  grep -q "d.hotkeys = &hk_amiga" "$PLAN/coreapp/atarist.cc" || fatal "work repo atarist.cc has no hotkey spec (git -C $PLAN pull)"
  cp "$PLAN/coreapp/atarist.cc" "$TRX/coreapp/cores/atarist.cc"
  echo "app: copied atarist.cc ($(cd "$TRX" && git status --short coreapp | wc -l) changed file(s) in coreapp)"
  cd "$TRX"
  CA_GROUP=atarist bash tests/coreapp/run.sh > "$PLAN/s12_out/app_test.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|stale" "$PLAN/s12_out/app_test.log" | head -20; fatal "CA_GROUP=atarist failed (log s12_out/app_test.log)"; }
  grep -E "^test atarist|^tests/coreapp" "$PLAN/s12_out/app_test.log" | tail -3
  echo "app: CA_GROUP=atarist green: OK"
}

stage_commit() {
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  cd "$TRX"
  local n; n=$(git status --short | grep -v -E " ($D|coreapp/cores/atarist.cc)" | wc -l || true)
  [ "$n" = 0 ] || { git status --short | grep -v -E " ($D|coreapp/cores/atarist.cc)" | head -5; fatal "changes outside $D: remove them (clockInfo.txt and tight_setup_hold_pins.txt in host/ come from s9.sh clk/paths)"; }
  git add "$D" coreapp/cores/atarist.cc
  if git diff --cached --quiet; then echo "commit: nothing to commit ($(git log --oneline -1))"; return 0; fi
  local msg="${MSG:-S12: keyboard order fix (st_kdelay), shift+3 = quote, x placeholders; menu hotkey for the ST (hk_amiga)}"
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name)}" commit --quiet \
    -m "$msg" \
    -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNki636dKxK7p1D5qcTd"
  echo "commit: $(git log --oneline -1)"
  [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "tree not clean after the commit (build_core.sh refuses untracked files)"; }
}

case "${1:-}" in
  prep) stage_prep;;
  app) mkdir -p "$PLAN/s12_out"; stage_app;;
  commit) stage_commit;;
  patchtest) bash "$S11" patchtest;;
  build) bash "$S11" build;;
  artifact) bash "$S11" artifact;;
  stick) bash "$S11" stick;;
  regs) stage_regs;;
  *) sed -n '2,12p' "$0"; exit 2;;
esac
