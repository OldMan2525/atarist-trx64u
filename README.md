# Atari ST / STe core for TRX64U-MultiCore

An Atari ST/STe (68000, MegaST-based: colour and mono video, YM2149, floppy A/B, ACSI hard disk,
IKBD keyboard/mouse/joystick) for the
[TRX64U-MultiCore](https://github.com/jondalar/TRX64U-MultiCore) host on the Commodore 64 Ultimate.
It is a large (flat, `.cfw`) core: host and core are one bitstream. Credits: [CREDITS.md](CREDITS.md).

**Status: early work in progress, working on hardware.** Core id `atarist`. Tested on a C64 Ultimate with
TRX64U-MultiCore host 0.2.0 (release build `a2a4013d`): EmuTOS desktop, keyboard, mouse, joystick, mono 71 Hz,
floppy read and write (WordPerfect), MicroEMACS and several games. Bugs remain: please report them in
[Issues](../../issues).

## Install
Download `atarist.cor` from the [latest release](../../releases/latest/download/atarist.cor) and put it in the
cores folder of the host. TODO(user): confirm the folder; the build produces `atarist-<hash>.cor`; release assets are named
`atarist.cor` (rename at release time).

## Files you must supply
Put these on the stick in `roms/atarist/`; none are included or distributed here:
- **TOS image**, 192 KB or 256 KB, extension `.img` (for example EmuTOS, or a TOS you own).
- **IKBD ROM** (HD6301 firmware), 4096 bytes, named `ikbd.rom` (also `ikbd.bin`, `hd6301v1st.img`,
  `hd6301v1_st.img`, `ikbd.img`).
- Optional floppy images (`.st`; `.msa` handling: TODO(user): confirm).

## Build
Built inside a TRX64U-MultiCore 0.2.0 tree (`cores/atarist/`), not standalone: `scripts/` hold the
steps (install into the tree, register the core id, build with `build_core.sh atarist`, Vivado 2024.1).
`trx/mono/build.sh` builds the flat bitstream; `tools/check_local.sh` compile-checks the RTL locally.
TODO(user): verify these steps from a clean checkout; the scripts assume `~/MegaST` and `~/TRX64U-MultiCore`.
See `docs/DEVELOPMENT.md`.

## Versioning
Core tag `vX.Y.Z` is built and tested against TRX64U-MultiCore host `X.Y.Z`.

## Provenance and checks
Upstream credits and what was changed: [NOTICE](NOTICE) and [PROVENANCE.md](PROVENANCE.md). `tools/check_no_roms.sh` checks that no ROM content is in the tree (run it before every release).

## Licence
GPL v3, see [LICENSE](LICENSE).
