#!/usr/bin/env bash
# S11 First board test of the Atari ST core. Lives in the work repo; works on the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
#   bash ~/atarist-sim/scripts/s11.sh prep       s9.sh prep (copies rtl/*.v incl. the S11 grey-palette change into the TRX tree, checks 1-5) + S11 marker check
#   bash ~/atarist-sim/scripts/s11.sh commit     one commit "S11: ..." in the TRX tree (idempotent; build_core.sh builds only committed state)
#   bash ~/atarist-sim/scripts/s11.sh roms       the ROM files in ~/atarist-roms: sizes, sha256, the names the app accepts (never copied anywhere)
#   bash ~/atarist-sim/scripts/s11.sh where      where the TRX docs say ROMs go on the stick (greps docs/manual/12-roms.md; prints, changes nothing)
#   bash ~/atarist-sim/scripts/s11.sh build      preflight (clean, committed, on atarist-core) + `build_core.sh atarist` (30-60 min: run it in tmux)
#   bash ~/atarist-sim/scripts/s11.sh artifact   the new .cfw/.cor: name, size, sha256, the route WNS of the build it came from
#   bash ~/atarist-sim/scripts/s11.sh stick      the copy list for the C64 Ultimate's USB stick (names and sha256; prints, copies nothing)
# Idempotent: prep and commit can be run again. Never puts a ROM, .mem, image or frame into any repo.
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-sim}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
ROMS=${ROMS:-$HOME/atarist-roms}
ART=${ART:-$HOME/trx64-artifacts}
BR=atarist-core
D=cores/atarist
BD=build_mono_atarist
OUT=$PLAN/s11_out
fatal() { echo "FATAL: $*"; exit 1; }
mkdir -p "$OUT"
export PATH="$HOME/bin:$PATH"

on_branch() {
  [ -d "$TRX/.git" ] || fatal "$TRX is not a git checkout"
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR (git -C $TRX branch --show-current)"
}

stage_prep() {
  [ -f "$PLAN/rtl/st_pixw.v" ] || fatal "$PLAN/rtl/st_pixw.v missing (git -C $PLAN pull)"
  grep -q 'S11-BRINGUP-BEGIN' "$PLAN/rtl/st_pixw.v" || fatal "the work repo's st_pixw.v has no S11 grey palette (git -C $PLAN pull)"
  bash "$PLAN/scripts/s9.sh" prep > "$OUT/prep.log" 2>&1 || { tail -8 "$OUT/prep.log"; fatal "s9.sh prep failed"; }
  grep -E "^prep:|^S9 check" "$OUT/prep.log" || true
  cd "$TRX"
  local n; n=$(grep -c 'S11-BRINGUP' "$D/rtl/st_pixw.v" || true)
  [ "$n" -ge 3 ] || fatal "$D/rtl/st_pixw.v lacks the S11 markers after prep (found $n)"
  grep -q 'BRINGUP_GREY(BRINGUP_GREY)' "$D/rtl/st_core.v" || fatal "$D/rtl/st_core.v does not pass BRINGUP_GREY"
  git merge-base --is-ancestor ab56beb6 HEAD 2>/dev/null && echo "prep: S10 commit ab56beb6 is in $BR: OK" || echo "prep: WARN ab56beb6 not found in $BR history (rebased?)"
  echo "prep: S11 grey palette present in the TRX tree: OK"
  git status --short | head -8
}

stage_commit() {
  on_branch
  cd "$TRX"
  # the S9 check that nothing outside cores/atarist changed
  local n; n=$(git status --short | grep -v " cores/atarist" | wc -l || true)
  [ "$n" = 0 ] || { git status --short | grep -v " cores/atarist" | head -5; fatal "changes outside cores/atarist: remove them (clockInfo.txt and tight_setup_hold_pins.txt in host/ come from s9.sh clk/paths)"; }
  git add "$D"
  if git diff --cached --quiet; then echo "commit: nothing to commit ($(git log --oneline -1))"; return 0; fi
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name)}" commit --quiet \
    -m "S11: bring-up grey palette (palette 0 = dark grey in st_pixw, BRINGUP_GREY; S13 removes)" \
    -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNkgADKAoXsLYk5mhhPp"
  echo "commit: $(git log --oneline -1)"
  [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "tree not clean after the commit (build_core.sh refuses untracked files)"; }
}

stage_roms() {
  [ -d "$ROMS" ] || fatal "$ROMS missing"
  local f s ok_tos=0 ok_ik=0
  for f in "$ROMS"/*; do
    [ -f "$f" ] || continue
    s=$(stat -c %s "$f")
    printf '%-28s %8d bytes  %s\n' "$(basename "$f")" "$s" "$(sha256sum "$f" | cut -c1-16)"
    case "$s" in 196608|262144) ok_tos=1;; 4096) ok_ik=1;; esac
  done
  [ "$ok_tos" = 1 ] || fatal "no TOS/EmuTOS image of 192 KB (196608) or 256 KB (262144 bytes) in $ROMS"
  [ "$ok_ik" = 1 ] || fatal "no 4096-byte IKBD ROM in $ROMS"
  echo "app accepts: TOS = any *.img of 192/256 KB (Auto = first by name; default name etos192uk.img);"
  echo "             IKBD ROM = one of ikbd.rom ikbd.bin hd6301v1st.img hd6301v1_st.img ikbd.img, exactly 4096 bytes"
  echo "roms: OK"
}

stage_where() {
  cd "$TRX"
  for f in docs/manual/12-roms.md docs/manual/*roms*.md; do
    [ -f "$f" ] || continue
    echo "--- $f"; grep -n -i -E "folder|stick|usb|/roms|roms/|directory|path" "$f" | head -14 | cut -c1-200
    break
  done
  echo "--- how the Amiga 1200 (same kind of core) names its ROM folder:"
  grep -rn -i -E "rom.*(folder|dir)|roms/" coreapp/src/romset.h coreapp/src/rom*.h 2>/dev/null | head -6 | cut -c1-200 || true
}

stage_build() {
  on_branch
  command -v build_core.sh >/dev/null || fatal "build_core.sh is not on the PATH (~/bin)"
  cd "$TRX"
  [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "tree not clean: build_core.sh builds only committed state (s11.sh commit)"; }
  git log -1 --format=%s | grep -q '^S11:' || fatal "HEAD is not the S11 commit (s11.sh prep, then commit)"
  command -v tmux >/dev/null && [ -z "${TMUX:-}" ] && echo "WARN: not inside tmux (tmux new -s build); an ssh drop kills a 30-60 min build"
  echo "build: $(git log --oneline -1)"
  rm -rf "$TRX/host/st_src_patched"; cp -r "$D/rtl/src" "$TRX/host/st_src_patched"
  ( cd "$TRX/host/st_src_patched" && patch -p2 --forward --quiet < "$TRX/$D/rtl/megast-trx.patch" ) || fatal "megast-trx.patch does not apply"
  grep -qx 'host/st_src_patched/' .git/info/exclude 2>/dev/null || echo 'host/st_src_patched/' >> .git/info/exclude
  grep -qx 'host/build_mono_atarist/' .git/info/exclude 2>/dev/null || echo 'host/build_mono_atarist/' >> .git/info/exclude
  [ -z "$(git status --porcelain)" ] || fatal "tree not clean after preparing host/st_src_patched"
  time build_core.sh atarist 2>&1 | tee "$OUT/build.log" | grep -E "=== (S9|bitstream|impl|post-route|kept)|WNS|timing failed|FATAL|ERROR|no bitstream|\.cfw|\.cor|sha256" | cut -c1-200 || true
  stage_artifact
}

stage_artifact() {
  local a b="$TRX/host/$BD" w
  a=$(ls -t "$ART"/atarist-* "$TRX"/dist/atarist* 2>/dev/null | grep -E '\.(cfw|cor)$' | head -1 || true)
  [ -n "$a" ] || fatal "no atarist .cfw/.cor in $ART or $TRX/dist (see $OUT/build.log)"
  echo "artifact: $a"
  echo "size:     $(stat -c %s "$a") bytes, $(date -r "$a" '+%F %T')"
  echo "sha256:   $(sha256sum "$a" | cut -d' ' -f1)"
  echo "tree:     $(git -C "$TRX" log --oneline -1)"
  if [ -f "$b/timing.rpt" ]; then
    w=$(grep -A2 'WNS(ns)' "$b/timing.rpt" | sed -n 3p || true)
    echo "timing:   WNS TNS WHS THS = $(echo "$w" | awk '{print $1, $2, $5, $6}')"
    echo "$w" | awk '{ exit !($1 < 0) }' && fatal "route WNS is negative: this goes to Opus, do not use this file" || true
    [ -f "$b/route_status.rpt" ] && grep -E "routing errors" "$b/route_status.rpt" | head -1 | cut -c1-80
  else echo "timing:   $b/timing.rpt missing (an older build?)"; fi
  [ "$(find "$a" -newer "$TRX/$D/rtl/st_pixw.v" | wc -l)" = 1 ] || echo "WARN: the artifact is older than the S11 RTL: not built from this state?"
}

stage_stick() {
  stage_roms
  local a; a=$(ls -t "$ART"/atarist-* 2>/dev/null | grep -E '\.(cfw|cor)$' | head -1 || true)
  [ -n "$a" ] || a=$(ls -t "$TRX"/dist/atarist* 2>/dev/null | grep -E '\.(cfw|cor)$' | head -1 || true)
  [ -n "$a" ] || fatal "no atarist .cfw/.cor yet (s11.sh build)"
  echo "== copy to the stick (scp from the VM to the Mac, then to the USB stick):"
  echo "core  : $a"
  echo "        sha256 $(sha256sum "$a" | cut -d' ' -f1)"
  for f in "$ROMS"/*; do [ -f "$f" ] && case "$(stat -c %s "$f")" in 196608|262144|4096) echo "rom   : $f  sha256 $(sha256sum "$f" | cut -c1-16)";; esac; done
}

case "${1:-}" in
  prep) stage_prep;;
  commit) stage_commit;;
  roms) stage_roms;;
  where) stage_where;;
  build) stage_build;;
  artifact) stage_artifact;;
  stick) stage_stick;;
  *) sed -n '2,11p' "$0"; exit 2;;
esac
