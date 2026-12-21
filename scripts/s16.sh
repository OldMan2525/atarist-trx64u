#!/usr/bin/env bash
# S16: release prep on host 0.3.4: overlay off + USB MIDI keyboard -> the ST's MIDI IN. Lives in the work repo.
#   bash ~/atarist-plan/scripts/s16.sh bench   st_midi bench (iverilog) + the USB-MIDI decoder's native test (g++); no TRX tree needed
#   bash ~/atarist-plan/scripts/s16.sh where   shows where the TRX tree builds usb_xinput.cc (usb_midi.cc must be built the same way)
#   bash ~/atarist-plan/scripts/s16.sh host    (after the 0.3.4 migration) copies usb_midi.{cc,h} into cores/atarist/app/lib
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
fatal() { echo "FATAL: $*"; exit 1; }
OUT="$PLAN/s16_out"; mkdir -p "$OUT"

case "${1:-}" in
bench)
  iverilog -g2012 -o "$OUT/tbm" "$PLAN/sim/s16/tb_midi.v" "$PLAN/rtl/st_midi.v" || fatal "iverilog"
  vvp -n "$OUT/tbm" | grep -E "^S16" | tee "$OUT/bench.log"
  grep -q PASS "$OUT/bench.log" || fatal "st_midi bench"
  g++ -Wall -o "$OUT/tum" "$PLAN/coreapp/usb/test_usb_midi.cc" || fatal "g++"
  "$OUT/tum" || fatal "usb_midi native test"
  echo "S16 bench: PASS" ;;
where)
  cd "$TRX"
  git grep -n "usb_xinput" -- ':!*.cc' ':!*.h' ':!docs' | head -20 ;;
host)
  # 0.3.x: usb_midi.cc is a source of the ST's own SDK app (upstream/app/sdk.toml -> cores/atarist/app/lib), NOT of the shared pad
  # library: the other cores' sdk.toml files stay untouched (the first version of this stage would have edited all of them).
  D="$TRX/cores/atarist/app/lib"
  [ -d "$D" ] || fatal "$D missing: the 0.3.4 migration (cores/atarist/app from upstream/app) comes first"
  cp "$PLAN/upstream/app/lib/usb_midi.cc" "$PLAN/upstream/app/lib/usb_midi.h" "$D/"
  grep -q usb_midi "$TRX/cores/atarist/app/sdk.toml" || fatal "cores/atarist/app/sdk.toml has no usb_midi.cc: copy upstream/app/sdk.toml"
  echo "host: usb_midi.{cc,h} in $D"; cd "$TRX"; git status --short cores/atarist/app | head -5 ;;
*) fatal "stage: bench | where | host" ;;
esac
