#!/usr/bin/env bash
# Build the Atari ST as a LARGE core (PLAN S9): the flat full bitstream, and with --app-bin the .cfw.
#
#   cores/atarist/mono/build.sh [--build-dir <name under host/>] [--stop synth|place|route]
#   cores/atarist/mono/build.sh --pack --bit host/build_mono_atarist/atarist_mono.bit --app-bin <coreapp.bin> [--out <dir>]
#
# Build: run it inside vivado-env:2024.1 (vivado on the PATH) at the repository root, e.g. on the builder
#   docker run --rm --name a1200-mono -v $PWD:/src -w /src vivado-env:2024.1 nice -n 15 timeout 3h cores/atarist/mono/build.sh
# Vivado's working directory is host/ (cores/atarist/mono/build_mono.tcl keeps only the output there and reads the host's files from its own copy, cores/atarist/mono/host/; nothing under host/ is
# edited). Output in host/<build-dir> (default build_mono_atarist): atarist_mono.bit, timing.rpt, utilization*.rpt, route_status.rpt,
# vivado.log. Exit 1 when there is no bitstream or the setup slack is negative.
# Pack: tools/pack_cfw_mc.sh makes atarist.cfw out of the bit and the generic application (coreapp.bin of tools/build_coreapp.sh);
# it needs the `container` CLI and the u64-build-env image (or --native inside it), not Vivado.
# The descriptor is cores/atarist/mono/core.toml, not core.toml: TRX_CORE_DESC points the tools at it (no pipeline stage reads it).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
export TRX_CORE_DESC="$HERE/core.toml"
CORE=atarist
BUILD="build_mono_$CORE" STOP=route PACK=0 BIT="" APPBIN="" OUT="$ROOT/dist"
while [ $# -gt 0 ]; do
  case "$1" in
    --build-dir) BUILD="$2"; shift 2;;
    --stop) STOP="$2"; shift 2;;
    --pack) PACK=1; shift;;
    --bit) BIT="$2"; shift 2;;
    --app-bin) APPBIN="$2"; shift 2;;
    --out) OUT="$2"; shift 2;;
    -h|--help) sed -n '2,14p' "$0"; exit 0;;
    *) echo "unknown option $1" >&2; exit 2;;
  esac
done

if [ "$PACK" = 1 ]; then
  [ -n "$BIT" ] && [ -n "$APPBIN" ] || { echo "--pack needs --bit and --app-bin" >&2; exit 2; }
  g="$(git -C "$ROOT" rev-parse --short=8 HEAD)"
  exec "$ROOT/tools/pack_cfw_mc.sh" --core "$CORE" --bit "$BIT" --app-bin "$APPBIN" \
    --id "$(git -C "$ROOT" rev-parse --abbrev-ref HEAD | tr '/' '-')-$g" --bit-commit "$g" --app-commit "$g" --out "$OUT"
fi

[ "$(python3 "$ROOT/tools/core_toml.py" get "$CORE" delivery)" = cfw ] || { echo "$CORE: $TRX_CORE_DESC does not say delivery = \"cfw\"" >&2; exit 1; }
[ -d "$ROOT/vendor/gideon/fpga" ] || { echo "vendor/gideon is missing: run tools/vendor_gideon.sh first" >&2; exit 1; }
b="$ROOT/host/$BUILD"
rm -rf "${b:?}"; mkdir -p "$b"
# The vendored MegaST sources stay pristine (sha256 in rtl/NOTICE): the build works on a copy with rtl/megast-trx.patch applied (patch -p2),
# and the copy's $readmem paths (fx68k microcode) point at the copy, because Vivado runs in host/.
S="$ROOT/cores/$CORE/rtl"
[ -d "$S/src" ] && [ -f "$S/megast-trx.patch" ] || { echo "FATAL: $S/src or megast-trx.patch missing (S1 vendor, S9 prep)" >&2; exit 1; }
# The vivado-env image has no `patch`: scripts/s9.sh makes the patched copy on the host (host/st_src_patched, not tracked) and the build
# uses it; without it (a host with patch) the build patches the copy itself.
if [ -d "$ROOT/host/st_src_patched" ]; then
  cp -r "$ROOT/host/st_src_patched" "$b/st_src"
else
  cp -r "$S/src" "$b/st_src"
  ( cd "$b/st_src" && patch -p2 --forward --quiet < "$S/megast-trx.patch" ) || { echo "FATAL: megast-trx.patch does not apply to rtl/src" >&2; exit 1; }
fi
if find "$b/st_src" -name '*.orig' -o -name '*.rej' | grep -q .; then echo "FATAL: patch left .orig/.rej files" >&2; exit 1; fi
for f in $(grep -rlE '\$readmem[bh]' "$b/st_src" --include='*.v' --include='*.sv'); do
  sed -i -E "s#([$]readmem[bh] *\( *\")((microrom|nanorom)\.mem\")#\1$b/st_src/AtariST_MiSTer/rtl/fx68k/\2#" "$f"
done
grep -rnE '\$readmem[bh]' "$b/st_src" --include='*.v' --include='*.sv' | sed 's|^.*/st_src/|  readmem: |' | cut -c1-150
if grep -rnE '\$readmem[bh] *\( *"ikbd' "$b/st_src" --include='*.v' --include='*.sv' | grep -q .; then echo "WARN: a \$readmem of the IKBD image is still in the sources (EXT_LOAD should skip it)" >&2; fi
export TRX_ST_SRC="$b/st_src"
envs=()
while IFS= read -r e; do [ -z "$e" ] || envs+=("$e"); done < <(python3 "$ROOT/tools/core_toml.py" env "$CORE")
export HOME="${HOME_VIVADO:-/tmp/vivado-home}"; mkdir -p "$HOME"
(cd "$ROOT/host" && env TRX_BUILD="$BUILD" TRX_STOP="$STOP" ${envs[@]+"${envs[@]}"} \
   vivado -mode batch -nojournal -log "$BUILD/vivado.log" -source "../cores/$CORE/mono/build_mono.tcl")
bit="$b/${CORE}_mono.bit"
if [ "$STOP" = route ]; then
  [ -f "$bit" ] && [ -f "$b/timing.rpt" ] || { echo "no bitstream; see $b/vivado.log" >&2; exit 1; }
  wns="$({ grep -A2 'WNS(ns)' "$b/timing.rpt" || true; } | sed -n 3p | awk '{print $1}')"
  echo "WNS $wns ns"
  awk -v w="${wns:-0}" 'BEGIN { exit !(w < 0) }' && { echo "timing failed" >&2; exit 1; }
  echo "$bit"
fi
