#!/usr/bin/env bash
# The Atari ST core on MultiCore v0.4.0 / SDK 0.10.0 for both FPGAs, in a build tree of its own (~/trx-atarist-040; no other core's tree is touched).
#   bash scripts/v0400.sh all      tree, app, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0400.sh tree     v0.4.0 + cores/atarist made by tools/gen_tree.py, every file compared with the tree the benches ran on; one commit
#   bash scripts/v0400.sh app      the ST's app from the published SDK 0.10.0 (the same for both FPGAs)
#   bash scripts/v0400.sh build    the XC7A100T's bitstream (Vivado); the XC7A50T's is the tested one of the release below (its gateware is unchanged, and that is checked)
#   bash scripts/v0400.sh pack     ~/trx64-artifacts/atarist-<commit>.cor and atarist_100T-<commit>.cor
#   bash scripts/v0400.sh bench    the S20 / S21 benches (verilator 5, iverilog, binutils-m68k-linux-gnu; optional, they ran in the workspace)
# Every step stops with "STOP:" and the reason. Safe to run again. scripts/both.sh has the steps every core shares.
# Env overrides: T (tree), UP / MUP (git URLs or paths of MultiCore, MegaST), MEGAST (a MegaST checkout), ART (output folder).
set -euo pipefail
ID=atarist; REPO=atarist-trx64u
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-040}; TAG=v0.4.0; BR=$ID-0.4.0
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}; MUP=${MUP:-git@github.com:freemchr/MegaST.git}; MC=6ad2928967a7c5349135927428ba2a7176c89cdd
REL50=v0.3.10; COM50=81435d25; COR50=6a5f4c6f4ce56e2bb72d19726c013132ec7c1b5dea645e81b6933b23c35668d2; GW50=d83f1f1f964905eb
source "$W/scripts/both.sh"

tree() {
  [ -z "$(git -C "$W" status --short)" ] || stop "$W has uncommitted changes (git -C $W status --short)"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  local t; for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes (git -C $T status --short)"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR"; else git checkout -q -b "$BR" "$TAG"; fi
  [ "$(git merge-base HEAD "$TAG")" = "$(git rev-parse "$TAG^{commit}")" ] || stop "$BR is not based on $TAG"
  local M=${MEGAST:-$HOME/MegaST}
  git -C "$M" cat-file -e "$MC" 2>/dev/null || { M=$HOME/MegaST-pin; [ -d "$M/.git" ] || git clone -q "$MUP" "$M" || stop "clone of MegaST"; git -C "$M" cat-file -e "$MC" || stop "MegaST has no commit $MC"; }
  python3 -I "$W/tools/gen_tree.py" "$T" "$M" || stop "the tree is not the tested one"
  [ "$(git hash-object cores/atarist/mono/host/bootrom_pkg.vhd)" = 886c4cff075681ba3df1a55db1cf78de51772815 ] || stop "wrong boot ROM in mono/host"
  [ -z "$(git status --short --ignored cores/atarist | grep '^!!')" ] || stop ".gitignore hides a file of cores/atarist"
  python3 tools/toml_a_list.py check atarist || stop "toml_a_list.py check atarist"
  python3 tools/core_toml.py --check || stop "core_toml.py --check"
  git add -A cores/atarist
  [ -z "$(git status --porcelain | grep -v '^[AMDR]  ')" ] || stop "changes outside cores/atarist"
  git diff --cached --quiet || g commit -q -m "atarist: large core on MultiCore 0.4.0 (work repo $(git -C "$W" rev-parse --short HEAD))"
  echo "tree: OK $(git log --oneline -1)"
}
bench() {
  local M=${MEGAST:-$HOME/MegaST} H=$T/cores/atarist/mono/host b=$OUT/bench; rm -rf "$b"; mkdir -p "$b"
  v() { local n=$1; shift; verilator --binary --timing -O3 --x-assign fast --no-assert -Wno-fatal -Wno-lint -Wno-style -CFLAGS -O2 --Mdir "$b/$n" "$@" > "$b/$n.log" 2>&1 || { grep Error "$b/$n.log" | head -3; stop "verilator $n"; }; "$b/$n"/V* | grep -v finish | tail -1; }
  echo "page flip:";       v flip --top-module tb -DN=16 "$W/sim/s20/tb_flip.v" "$H/pix_layer.v"
  echo "HDMI and A/V:";    v dual --top-module tb -DSTD=2 -DBURST=60 "$W/sim/s20/tb_dual.v" "$H/pix_layer.v" "$H/av_rgb.v" "$T/cores/common/av_port.v"
  echo "mirror, busy:";    v vfb --top-module tb_vfb_busy "$W/sim/s20/tb_vfb_busy.v" "$W"/rtl/st_{vfb,afifo_rr,ce}.v
  echo "MIDI OUT:";        v midi --top-module tb_midi_out -DFAW=4 "$W/sim/s20/tb_midi_out.v" "$W"/rtl/st_{midi_rx,afifo_rr,ce}.v "$M/CORE/AtariST_MiSTer/rtl/acia.v"
  g++ -DUSB_MIDI_NATIVE_TEST -I "$W/upstream/app/lib" -o "$b/tmo" "$W/sim/s20/test_usb_midi_out.cc" "$W/upstream/app/lib/usb_midi.cc" && "$b/tmo"
  echo "MIDI IN, load:";   v link --top-module tb_link "$W/sim/s21/tb_link.v" "$W/sim/s21/old_midi.v" "$W"/rtl/st_{midi,ce,ikbd_ce}.v "$M/CORE/AtariST_MiSTer/rtl/acia.v"
  echo "keyboard, load:";  ARGS="+ms=400 +lat=45" bash "$W/sim/s21/sys/run.sh" "$M" "$b/kbd" 2>&1 | grep 'S21' | tail -1
  echo "whole core:";      bash "$W/sim/s20/sys/run.sh" "$M" "$b/sys" 2>&1 | grep 'S20' | tail -1
}
if [ "${1:-}" = bench ]; then bench; else main "$@"; fi
