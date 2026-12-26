# shellcheck shell=bash
# The units of atarist (T<NN> P3, as cores/amiga1200/app/tests/units.sh). tests/coreapp/run.sh sources this file at its end, with every variable and function of the shared harness set;
# the test programs, sources and headers of this folder win over the shared ones for this app (CORE_TESTS, find_src, tpath).
TESTS_ST="$ROOT/cores/atarist/app/tests"
source "$TESTS_ST/atarist_drv.sh"
STLIB="$ROOT/cores/atarist/app/lib"   # the Atari ST's library lives in its own repository part (cores/atarist/app/lib)
atarist_drv_dir "$T/sttab" || { echo "coreapp: the Atari ST's driver table was not generated" >&2; exit 1; }   # atarist_regs.h names the registers through it
# stapp CMD... builds as the Atari ST's app: its library, its table, TEST_APP_ATARIST
INC_ST=(-DTEST_APP_ATARIST=1 -I"$TESTS_ST" -DGOLDEN_DIR=\"$TESTS_ST/golden\" -I"$STLIB" -I"$T/sttab/drv")
for i in "${INC[@]}"; do case "$i" in "-I$T/drv"|-DGOLDEN_DIR=*) ;; *) INC_ST+=("$i") ;; esac; done
stapp() { local INC=("${INC_ST[@]}") CORE_TESTS="$TESTS_ST" CA_APP=atarist APPLIB="$STLIB"; "$@"; }
ST="atarist.cc usb_midi_stub.cc menuctl.cc picklist.cc filemgr.cc menukeytab.cc menuflows.cc menuvlist.cc lineedit.cc menutree.cc $BASEL"
STD="desc_check.cc overlay.cc descrec.cc $ST"
# the data description (desc.toml, record 6) against the compiled-in descriptor, field by field
RARGS="$BUN/app" stapp run atarist_descgen test_descgen.cc compiled_table.cc libfiles.cc libmenu.cc bundle.cc mediumwait.cc libload.cc screensvc.cc libscan.cc instfiles.cc instcore.cc start.cc handover.cc $STD
# S20: the Viking picture on a model of the pixel layer, the card's clear at a release, MIDI OUT
stapp run atarist_viking test_viking.cc $ST
