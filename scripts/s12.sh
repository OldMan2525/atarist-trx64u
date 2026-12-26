#!/usr/bin/env bash
# S12 Feature board tests of the Atari ST core. Lives in the work repo; works on the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
# It reuses s11.sh for prep / patchtest / build / artifact / stick (same tree, same build_core.sh lane) and adds its own commit.
#   bash ~/atarist-plan/scripts/s12.sh prep       s11.sh prep (copies rtl/*.v into the TRX tree, checks) + the S12 crop defaults must be in the TRX copy
#   bash ~/atarist-plan/scripts/s12.sh app        copies coreapp/atarist.cc, atarist_regs.h, tests/test_atarist.cc into the TRX tree and runs CA_GROUP=atarist (1-2 min)
#   bash ~/atarist-plan/scripts/s12.sh commit     one commit "S12: ..." in the TRX tree (idempotent; message in $MSG or the default)
#   bash ~/atarist-plan/scripts/s12.sh patchtest  = s11.sh patchtest
#   bash ~/atarist-plan/scripts/s12.sh build      = s11.sh build (preflight + build_core.sh atarist, ~35 min: run it in tmux)
#   bash ~/atarist-plan/scripts/s12.sh artifact   the new .cor: name, size, sha256, the WNS of this build (negative = FATAL, goes to Opus)
#   bash ~/atarist-plan/scripts/s12.sh stick      the copy list for the USB stick
#   bash ~/atarist-plan/scripts/s12.sh regs       the crop defaults in the work repo and in the TRX tree, side by side
#   bash ~/atarist-plan/scripts/s12.sh bench      step 1 (Opus): sim/s12/tb_ikpause.v (Freeze vs the IKBD -> ACIA link, MegaST's acia.v) in its
#                                                 3 modes (0 must PASS, 1 and 2 must FAIL), tb_kdelay (keyboard v2) and its control, then the s5 / s7 / s8 / s3 benches (~10 min)
# Idempotent. Never puts a ROM, .mem, image or frame into any repo.
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BR=${BR:-atarist-core}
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
  cp "$PLAN/coreapp/atarist_regs.h" "$TRX/coreapp/cores/atarist_regs.h"
  cp "$PLAN/tests/test_atarist.cc" "$TRX/tests/coreapp/test_atarist.cc"
  echo "app: copied atarist.cc, atarist_regs.h, test_atarist.cc ($(cd "$TRX" && git status --short coreapp | wc -l) changed file(s) in coreapp)"
  cd "$TRX"
  CA_GROUP=atarist bash tests/coreapp/run.sh > "$PLAN/s12_out/app_test.log" 2>&1 || { grep -E "FAIL|error:|CONTROL|stale" "$PLAN/s12_out/app_test.log" | head -20; fatal "CA_GROUP=atarist failed (log s12_out/app_test.log)"; }
  grep -E "^test atarist|^tests/coreapp" "$PLAN/s12_out/app_test.log" | tail -3
  echo "app: CA_GROUP=atarist green: OK"
}

ACIA=${ACIA:-$HOME/MegaST/CORE/AtariST_MiSTer/rtl/acia.v}
ACIA_SHA=f86dba6d7ee4cffb8a845e0ff5bc31a87bc1446676558bb9c3dea1b2918cc2ea   # MiSTer-devel/AtariST_MiSTer master, the copy the bench was written against

stage_bench() {
  local out="$PLAN/s12_out/bench"; rm -rf "$out"; mkdir -p "$out"
  [ -f "$ACIA" ] || fatal "no $ACIA (set ACIA=<path of MegaST's acia.v>)"
  if ! command -v iverilog >/dev/null 2>&1; then
    [ -f ~/tools/oss-cad-suite/environment ] || fatal "no iverilog and no OSS CAD Suite"
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
  local sha; sha=$(sha256sum "$ACIA" | cut -c1-64)
  [ "$sha" = "$ACIA_SHA" ] && echo "bench: acia.v = the MiSTer copy (sha256 ${sha:0:16}...)" || echo "bench: NOTE acia.v differs from the MiSTer copy (sha256 ${sha:0:16}...): the result still counts, say so"
  local m
  for m in 0 1 2; do
    iverilog -g2012 -P tb_ikpause.MODE=$m -o "$out/ikp$m" "$PLAN/sim/s12/tb_ikpause.v" "$PLAN/rtl/st_ce.v" "$PLAN/rtl/st_ikbd_ce.v" "$PLAN/sim/s21/old_ikbd_ce.v" "$ACIA" > "$out/iv$m.log" 2>&1 \
      || { grep -v timescale "$out/iv$m.log" | head; fatal "iverilog MODE=$m"; }
    vvp -n "$out/ikp$m" > "$out/ikp$m.log" 2>&1 &
  done
  wait
  for m in 0 1 2; do grep -E "^tb_ikpause MODE=$m: (sent|PASS|FAIL)" "$out/ikp$m.log" || fatal "MODE=$m gave no result (log $out/ikp$m.log)"; done
  grep -q "MODE=0: PASS" "$out/ikp0.log" || fatal "the fix (MODE=0) does not pass"
  grep -q "MODE=1: FAIL" "$out/ikp1.log" || fatal "negative control MODE=1 (old wiring) passed: the bench does not see the defect"
  grep -q "MODE=2: FAIL" "$out/ikp2.log" || fatal "negative control MODE=2 (IKBD held, debt kept) passed"
  echo "bench: tb_ikpause: fix PASS, both controls FAIL: OK"
  local b
  for b in 0 1; do
    iverilog -g2012 -P tb_kdelay.BYP=$b -o "$out/kd$b" "$PLAN/sim/s12/tb_kdelay.v" "$PLAN/rtl/st_keys.v" > "$out/kdiv$b.log" 2>&1 || fatal "iverilog tb_kdelay BYP=$b"
    vvp -n "$out/kd$b" > "$out/kd$b.log" 2>&1 || true
  done
  grep -q "kdelay bench: .* PASS" "$out/kd0.log" || { tail -3 "$out/kd0.log"; fatal "tb_kdelay does not pass"; }
  grep -q "FAIL" "$out/kd1.log" || fatal "tb_kdelay control BYP=1 passed: the bench does not see the release order"
  echo "bench: tb_kdelay: $(grep -o '[0-9]* scenarios, PASS' "$out/kd0.log"), control FAIL: OK"
  for b in 0 1; do
    iverilog -g2012 -P tb_fdwp.CTL=$b -o "$out/fw$b" "$PLAN/sim/s12/tb_fdwp.v" "$PLAN/rtl/st_fdwp.v" > "$out/fwiv$b.log" 2>&1 || fatal "iverilog tb_fdwp CTL=$b"
    vvp -n "$out/fw$b" > "$out/fw$b.log" 2>&1 || true
  done
  grep -q "fdwp bench (CTL=0): .* PASS" "$out/fw0.log" || { tail -4 "$out/fw0.log"; fatal "tb_fdwp does not pass"; }
  grep -q "FAIL" "$out/fw1.log" || fatal "tb_fdwp control CTL=1 passed"
  echo "bench: tb_fdwp: $(grep -o '[0-9]* checks, 0 errors, PASS' "$out/fw0.log"), control FAIL: OK"
  for b in s5 s7 s8; do bash "$PLAN/scripts/$b.sh" bench 2>&1 | tail -2 | sed "s/^/$b: /"; done
  bash "$PLAN/scripts/s3.sh" bench_iv 2>&1 | tail -2 | sed "s/^/s3: /"
}

stage_commit() {
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  cd "$TRX"
  local n; n=$(git status --short | grep -v -E " ($D|coreapp/cores/atarist.cc|coreapp/cores/atarist_regs.h|tests/coreapp/test_atarist.cc|tests/coreapp/golden/|coreapp/src/video.h|coreapp/src/video.cc)" | wc -l || true)
  [ "$n" = 0 ] || { git status --short | grep -v -E " ($D|coreapp/cores/atarist.cc|coreapp/cores/atarist_regs.h|tests/coreapp/test_atarist.cc|tests/coreapp/golden/|coreapp/src/video.h|coreapp/src/video.cc)" | head -5; fatal "changes outside $D: remove them (clockInfo.txt and tight_setup_hold_pins.txt in host/ come from s9.sh clk/paths)"; }
  git add "$D" coreapp/cores/atarist.cc coreapp/cores/atarist_regs.h tests/coreapp/test_atarist.cc
  git add tests/coreapp/golden
  git add coreapp/src/video.h coreapp/src/video.cc 2>/dev/null || true   # S14: the alt-picture front buffer (tools/s14_host.py)
  if git diff --cached --quiet; then echo "commit: nothing to commit ($(git log --oneline -1))"; return 0; fi
  local msg="${MSG:-S15: SHIFT LOCK filter (st_shlk) and Help on shift + pound}"
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name)}" commit --quiet \
    -m "$msg" \
    -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNkgMmqXKtFdHiECK2W4"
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
  bench) mkdir -p "$PLAN/s12_out"; stage_bench;;
  *) sed -n '2,12p' "$0"; exit 2;;
esac
