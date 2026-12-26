#!/usr/bin/env bash
# S9 Mono shell and synth for the Atari ST core. Lives in the work repo; builds in the TRX tree (~/TRX64U-MultiCore, branch atarist-core).
#   bash ~/atarist-plan/scripts/s9.sh prep      switch the TRX tree to atarist-core, copy the RTL, fold the MegaST patches into rtl/megast-trx.patch,
#                                               make cores/atarist/mono (core.toml, build.sh, build_mono.tcl, st_timing.xdc, host copy), then check
#   bash ~/atarist-plan/scripts/s9.sh check     the S9 checks 1-5 (no Vivado)
#   bash ~/atarist-plan/scripts/s9.sh commit    one commit "S9: Mono shell and synth" in the TRX tree (after check is OK)
#   bash ~/atarist-plan/scripts/s9.sh synth     build.sh --stop synth in the vivado-env:2024.1 container (about 10-15 min; run it in tmux), then report
#   bash ~/atarist-plan/scripts/s9.sh report    the utilisation of core + glue from the synth reports (also after route: ROUTED=1)
#   bash ~/atarist-plan/scripts/s9.sh route     the full build (30-60 min, tmux), then route_status, WNS and the utilisation
#   bash ~/atarist-plan/scripts/s9.sh exp       diagnosis of the hang after synth_design: two variants in parallel, 20 min limit
#   bash ~/atarist-plan/scripts/s9.sh paths     the ST clock's worst paths and the BUFGCE CE paths from the routed checkpoint (side check)
#   bash ~/atarist-plan/scripts/s9.sh clk       timing diagnosis (s9_clk.tcl): is the ST clock group applied, what misses without it (DCP=...)
# Idempotent: prep rewrites cores/atarist/rtl/st_*.v, megast-trx.patch and cores/atarist/mono from the work repo every time.
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BR=${BR:-atarist-core}
D=cores/atarist
BD=build_mono_atarist
OUT=$PLAN/s9_out
OWN="st_core st_regs st_eport st_mem st_ce st_ikbd_ce ikbd_rom_ld st_pixw st_font5x7 st_fdd st_afifo_rr st_keys st_joy st_mouse st_audio st_fdwp st_vfb st_midi st_midi_rx st_hdd st_bmux layer2_atarist"
fatal() { echo "FATAL: $*"; exit 1; }
mkdir -p "$OUT"

stage_prep() {
  [ -d "$TRX/.git" ] || fatal "$TRX is not a git checkout"
  cd "$TRX"
  local cur; cur=$(git branch --show-current)
  if [ "$cur" != "$BR" ]; then
    [ -z "$(git status --porcelain)" ] || fatal "TRX tree is on $cur and not clean: commit or stash first"
    git checkout --quiet "$BR" || fatal "no branch $BR (run scripts/s1_vendor.sh vendor first)"
    echo "prep: switched $cur -> $BR ($(git rev-parse --short HEAD))"
  else
    echo "prep: on $BR ($(git rev-parse --short HEAD))"
  fi
  [ -d "$D/rtl/src" ] || fatal "$D/rtl/src missing: run scripts/s1_vendor.sh vendor"
  grep -qx 'host/build_mono_atarist/' .git/info/exclude 2>/dev/null || echo 'host/build_mono_atarist/' >> .git/info/exclude
  grep -qx 'host/build_exp_*/' .git/info/exclude 2>/dev/null || echo 'host/build_exp_*/' >> .git/info/exclude
  # the ST's own RTL
  local f
  for f in $OWN; do [ -f "$PLAN/rtl/$f.v" ] || fatal "$PLAN/rtl/$f.v missing (git pull in $PLAN)"; cp -p "$PLAN/rtl/$f.v" "$D/rtl/$f.v"; done
  # layer2_atarist.v is generated from the Amiga's wrapper: it must still be what tools/mk_layer2.py makes of the tree's layer2_amiga.v
  [ -f cores/amiga/layer2_amiga.v ] || fatal "cores/amiga/layer2_amiga.v missing in the TRX tree"
  python3 -I "$PLAN/tools/mk_layer2.py" cores/amiga/layer2_amiga.v > "$OUT/layer2_atarist.regen.v" || fatal "mk_layer2.py stopped (the Amiga wrapper changed?)"
  if ! cmp -s "$OUT/layer2_atarist.regen.v" "$D/rtl/layer2_atarist.v"; then
    cp "$OUT/layer2_atarist.regen.v" "$D/rtl/layer2_atarist.v"; echo "prep: layer2_atarist.v differs from the work repo's: regenerated from this tree's layer2_amiga.v"
  fi
  # the patch: S2 + S4 + S9 RTL hunks, dry run on a copy of the pristine sources
  python3 -I "$PLAN/tools/s9_fold.py" "$PLAN" > "$OUT/megast-trx.patch" || fatal "s9_fold.py failed"
  rm -rf "$OUT/srccopy"; cp -r "$D/rtl/src" "$OUT/srccopy"
  ( cd "$OUT/srccopy" && patch -p2 --forward --no-backup-if-mismatch < "$OUT/megast-trx.patch" > "$OUT/patch_dry.log" 2>&1 ) || { tail -20 "$OUT/patch_dry.log"; fatal "megast-trx.patch does not apply to rtl/src"; }
  if find "$OUT/srccopy" -name '*.rej' -o -name '*.orig' | grep -q .; then fatal "patch left .rej/.orig"; fi
  cp "$OUT/megast-trx.patch" "$D/rtl/megast-trx.patch"
  echo "prep: megast-trx.patch = S2 + S4 + S9 RTL hunks, applies cleanly ($(grep -c '^diff' "$D/rtl/megast-trx.patch") files)"
  # the IKBD clock note: a BUFGCE'd clk_2 has one base clock wide pulses; a negedge in the IKBD logic would see a 14.5 ns phase
  local ne; ne=$(grep -rln 'negedge' "$OUT/srccopy/AtariST_MiSTer/rtl/ikbd" 2>/dev/null | wc -l || true)
  echo "prep: files with negedge under ikbd/: $ne"
  # mono
  mkdir -p "$D/mono"
  for f in core.toml build.sh build_mono.tcl st_timing.xdc mk_st_src.py; do cp -p "$PLAN/trx/mono/$f" "$D/mono/$f"; done
  chmod +x "$D/mono/build.sh"
  python3 -I "$PLAN/tools/mk_host.py" "$TRX"
  echo "prep: OK"
  stage_check
}

stage_check() {
  cd "$TRX"
  local bad=0 n
  [ "$(git branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  n=$(git status --short | grep -v " cores/atarist" | wc -l || true)
  if [ "$n" = 0 ]; then echo "S9 check 1: git status outside cores/atarist empty: OK"; else echo "S9 check 1: FAIL ($n lines outside cores/atarist)"; git status --short | grep -v " cores/atarist" | head -5; bad=1; fi
  n=$(find "$D" \( -iname '*ikbd*.mem' -o -iname '*ikbd*.hex' -o -iname '*.rom' -o -iname '*.img' -o -iname '*.st' -o -iname '*.msa' -o -iname 'tos*' -o -iname 'etos*' \) -not -name '*.v' -not -name '*.sv' | wc -l || true)
  if [ "$n" = 0 ]; then echo "S9 check 2: no ROM, IKBD firmware or disk image under cores/atarist: OK"; else echo "S9 check 2: FAIL ($n files)"; bad=1; fi
  if git diff --quiet -- "$D/rtl/src"; then
    rm -rf "$OUT/srccopy"; cp -r "$D/rtl/src" "$OUT/srccopy"
    if ( cd "$OUT/srccopy" && patch -p2 --forward --no-backup-if-mismatch < "$TRX/$D/rtl/megast-trx.patch" > /dev/null 2>&1 ); then
      echo "S9 check 3: rtl/src untouched, megast-trx.patch applies (S2+S4+S9): OK"
    else echo "S9 check 3: FAIL (the patch does not apply)"; bad=1; fi
  else echo "S9 check 3: FAIL (rtl/src is modified)"; bad=1; fi
  if python3 tools/core_toml.py --check > "$OUT/toml.log" 2>&1; then echo "S9 check 4: tools/core_toml.py --check passes with the mono descriptor: OK"
  else echo "S9 check 4: FAIL"; tail -5 "$OUT/toml.log"; bad=1; fi
  local miss=0 f
  for f in $OWN; do [ -f "$D/rtl/$f.v" ] || { echo "  missing $D/rtl/$f.v"; miss=1; }; done
  for f in core.toml build.sh build_mono.tcl st_timing.xdc host/top.v; do [ -f "$D/mono/$f" ] || { echo "  missing $D/mono/$f"; miss=1; }; done
  grep -q 'CLKOUT3_DIVIDE(29)' "$D/mono/host/top.v" && grep -q 'st_base_raw(st_mmcm)' "$D/mono/host/top.v" || { echo "  host copy lacks the ST clock edits"; miss=1; }
  [ -d vendor/gideon/fpga ] || { echo "  vendor/gideon/fpga missing: tools/vendor_gideon.sh"; miss=1; }
  if [ "$miss" = 0 ]; then echo "S9 check 5: files, host copy edits and vendor/gideon present: OK"; else echo "S9 check 5: FAIL"; bad=1; fi
  [ "$bad" = 0 ] && echo "S9 checks 1-5: OK" || { echo "S9 checks: FAIL"; exit 1; }
}

stage_commit() {
  cd "$TRX"
  stage_check
  git add "$D"
  git diff --cached --quiet && { echo "commit: nothing to commit"; return 0; }
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name)}" commit --quiet -m "S9: Mono shell and synth for the Atari ST core (cores/atarist/mono, st_core, megast-trx.patch)" && echo "commit: $(git log --oneline -1)"
}

prep_src() {    # the image has no `patch`: the patched copy of the MegaST sources is made here (pristine rtl/src + megast-trx.patch)
  cd "$TRX"
  rm -rf host/st_src_patched; cp -r "$D/rtl/src" host/st_src_patched
  ( cd host/st_src_patched && patch -p2 --forward --quiet < "$TRX/$D/rtl/megast-trx.patch" ) || fatal "megast-trx.patch does not apply to rtl/src"
  grep -qx 'host/st_src_patched/' .git/info/exclude 2>/dev/null || echo 'host/st_src_patched/' >> .git/info/exclude
}

run_build() {   # run_build <build.sh args...>; env: CNAME (container name), TMO (timeout), SKIP_SRC=1 (patched copy already made),
                # TRX_NOXDC / TRX_SYNTH_EXTRA (experiments, passed into the container)
  cd "$TRX"
  command -v docker >/dev/null || fatal "no docker"
  [ "${SKIP_SRC:-0}" = 1 ] || prep_src
  local cn=${CNAME:-st-mono} e=()
  [ -z "${TRX_NOXDC:-}" ] || e+=(-e TRX_NOXDC="$TRX_NOXDC")
  [ -z "${TRX_SYNTH_EXTRA:-}" ] || e+=(-e TRX_SYNTH_EXTRA="$TRX_SYNTH_EXTRA")
  [ -z "${TRX_PRE:-}" ] || e+=(-e TRX_PRE="$TRX_PRE")
  docker run --rm --init --shm-size=8g --name "$cn" ${e[@]+"${e[@]}"} -v "$TRX":/src -w /src vivado-env:2024.1 nice -n 15 timeout "${TMO:-3h}" "${BSCRIPT:-cores/atarist/mono/build.sh}" "$@" 2>&1 | tee "$OUT/build_${cn}.log" | grep -E "=== (S9|bitstream|impl|post-route|kept)|WNS|timing failed|FATAL|ERROR|CRITICAL WARNING: \[(Synth|Vivado|Designutils|Constraints|Timing)|no bitstream|readmem" | cut -c1-200 || true
}

# S9 diagnosis of the hang after synth_design: variants side by side (each stopped after 20 min), no routing
#   c = thread limits 1 (set_param), d = control: the Amiga 1200 mono build, --stop synth, same container setup
stage_exp() {
  cd "$TRX"; command -v docker >/dev/null || fatal "no docker"
  prep_src
  ( SKIP_SRC=1 CNAME=st-expc TMO=20m TRX_PRE="set_param general.maxThreads 1; set_param synth.maxThreads 1" run_build --build-dir build_exp_c --stop synth > "$OUT/exp_c.txt" 2>&1 ) &
  ( SKIP_SRC=1 CNAME=st-expd TMO=20m BSCRIPT=cores/amiga1200/mono/build.sh run_build --build-dir build_exp_d --stop synth > "$OUT/exp_d.txt" 2>&1 ) &
  wait
  local v
  for v in c d; do
    if [ -f "host/build_exp_$v/utilization_hier_synth.rpt" ]; then echo "exp $v: synth completed, report written"; else echo "exp $v: NO report (hung or failed); last log line: $(tail -1 "host/build_exp_$v/vivado.log" | cut -c1-120)"; fi
  done
}

stage_report() {
  local b="$TRX/host/$BD" rpt
  if [ "${ROUTED:-0}" = 1 ]; then rpt="$b/utilization_hier.rpt"; else rpt="$b/utilization_hier_synth.rpt"; fi
  [ -f "$rpt" ] || fatal "$rpt missing (run synth / route first)"
  awk -F'|' -v lim=17000 -v tl=58 '
    function trim(s) { gsub(/^ +| +$/, "", s); return s }
    /^\| *Instance/ { next }
    /^\|/ && NF > 11 {
      inst = $2; ind = match(inst, /[^ ]/) - 1; name = trim(inst); mod = trim($3); lut = trim($4) + 0; ff = trim($8) + 0; r36 = trim($9) + 0; r18 = trim($10) + 0; dsp = trim($11) + 0
      if (!inl2 && mod == "layer2") { inl2 = 1; l2ind = ind; l2lut = lut; l2ff = ff; l2r36 = r36; l2r18 = r18; l2dsp = dsp; printf("%-28s %-22s %7d LUT %7d FF %4d RAMB36 %4d RAMB18 %3d DSP\n", name, mod, lut, ff, r36, r18, dsp); next }
      if (inl2) {
        if (ind <= l2ind) { inl2 = 0; next }
        if (lut >= 250 && ind <= l2ind + 8) printf("%-28s %-22s %7d LUT %7d FF %4d RAMB36 %4d RAMB18 %3d DSP\n", name, mod, lut, ff, r36, r18, dsp)
      }
    }
    END {
      tiles = l2r36 + l2r18 / 2
      printf("S9 util: core + glue (layer2) = %d LUT (limit %d), %.1f BRAM tiles (limit %d), %d FF, %d DSP: %s\n", l2lut, lim, tiles, tl, l2ff, l2dsp, (l2lut <= lim && tiles <= tl) ? "OK" : "OVER")
    }' "$rpt" | tee "$OUT/report.txt" | head -40
  local tot; tot="$b/utilization${ROUTED:+}$( [ "${ROUTED:-0}" = 1 ] || echo _synth ).rpt"
  grep -E "^\| (Slice LUTs|Block RAM Tile|DSPs)" "$tot" 2>/dev/null | cut -c1-90 || true
}

stage_route() {
  run_build
  local b="$TRX/host/$BD"
  [ -f "$b/route_status.rpt" ] || fatal "no route_status.rpt: see $b/vivado.log"
  echo "--- route_status"; grep -E "routing errors|fully routed|unrouted|Fully routed" "$b/route_status.rpt" | cut -c1-100 || true
  echo "--- timing"; grep -A3 'WNS(ns)' "$b/timing.rpt" | head -5 || true
  ROUTED=1 stage_report
}

stage_paths() {
  cd "$TRX"
  docker run --rm --init --shm-size=8g -v "$TRX":/src -v "$PLAN":/plan -w /src/host vivado-env:2024.1 vivado -mode batch -nojournal -nolog -source /plan/scripts/s9_paths.tcl -tclargs "$BD" "/plan/s9_out/paths.txt" "${DCP:-routed_pass1.dcp}" > "$OUT/paths.log" 2>&1 || { tail -5 "$OUT/paths.log"; fatal "vivado failed"; }
  head -150 "$OUT/paths.txt"
}

stage_clk() {
  cd "$TRX"
  grep -nE "st_timing|set_clock_groups" "host/$BD/vivado.log" 2>/dev/null | cut -c1-200 | head -8 || true
  docker run --rm --init --shm-size=8g -v "$TRX":/src -v "$PLAN":/plan -w /src/host vivado-env:2024.1 vivado -mode batch -nojournal -nolog -source /plan/scripts/s9_clk.tcl -tclargs "$BD" "/plan/s9_out/clk.txt" "${DCP:-routed_pass1.dcp}" > "$OUT/clk.log" 2>&1 || { tail -5 "$OUT/clk.log"; fatal "vivado failed"; }
  grep -c . "$OUT/clk.txt"
}

case "${1:-}" in
  prep) stage_prep;;
  check) stage_check;;
  commit) stage_commit;;
  synth) run_build --stop synth; stage_report;;
  report) stage_report;;
  route) stage_route;;
  paths) stage_paths;;
  clk) stage_clk;;
  exp) stage_exp;;
  *) sed -n '2,14p' "$0"; exit 2;;
esac
