# Development notes (Atari ST core)

> **0.4.0 note (2026-12-30):** v0.4.0 is built with `scripts/v0400.sh` (MultiCore v0.4.0, SDK 0.10.0) for the XC7A50T and the XC7A100T.
> **0.3.10 note (2026-12-29):** v0.3.10 was built with `scripts/v0310.sh` (MultiCore v0.3.10, SDK 0.9.0), which replaces `scripts/s20.sh`.
> **0.3.8 note (2026-12-26):** v0.3.8 was built with `scripts/s20.sh` (README "Build"). `sim/s20` holds its benches; `sim/s20/sys/run.sh` runs a 68000 program on the whole core.
> v0.3.8.1: `sim/s21` (keyboard and MIDI IN while the machine lags and catches up; `sim/s21/sys/run.sh` on the whole core).

> **0.3.6 note (2026-12-21):** the steps below describe the 0.2.x builds. From v0.3.6 the core is built with `scripts/s18.sh`
> (branch / prep / commit / build / pack, see README "Build"); `scripts/s16.sh` and `scripts/s17.sh` hold the MIDI and hard disk benches.

Condensed from the former PLAN.md working diary.

## Architecture
- Core id `atarist`, large (flat, `.cfw`) core on the XC7A50T and the XC7A100T, `experimental = true`, host 0.2.0.
- Machine: MegaST `atarist_m65` (fx68k, GST MCU/shifter, MFP, YM2149, fdc1772, Blitter, HD6301 IKBD),
  small parameterised patches in `patches/` (default = upstream behaviour).
- ST RAM (512 KB to 4 MB) lives in DDR2 behind a cache with a whole-machine stall on a miss (`rtl/st_mem.v`).
  The ST clock is a BUFGCE-gated clock from a ~34 MHz base with an NCO (`rtl/st_ce.v`) for the exact 32.084 MHz average.
  IKBD runs at 2.005 MHz, divided from the machine's own clock edges since v0.3.8.1 (`st_ikbd_ce.v`).
- Video: always a 640x400 layer; colour is line-doubled in the frame writer (`st_pixw.v`, `st_vfb.v`); colour/mono switch at frame start.
- TOS (192/256 KB) is loaded by the host app into the DDR2 window (rom_set); the 4 KB IKBD ROM is copied to BRAM at reset (`ikbd_rom_ld.v`).
- Floppies: raw images in window slots with a dirty log, sector server in gateware (`st_fdd.v`, `st_fdwp.v`).
- Layout: `rtl/` glue, `coreapp/` host app descriptor, `trx/mono/` build, `patches/`, `sim/s*`, `tests/`, `tools/`, `scripts/`.

## Status
- Synthesis: about 13,000 LUT; closes timing on the -1 50T (WNS +0.03 to +0.13 ns across builds; tight).
- Hardware: EmuTOS desktop reached 24 Nov 2026; later builds fixed floppy swap, live write protect, keyboard mapping.
- Viking/SM194 1280x1024 mono (S14) works on hardware (build `a2a4013d`, WNS +0.074 ns): setting 'Viking card', Mono, EmuTOS 192K, `mist_vhi.prg` in AUTO; whole desktop centred, back to the ST picture with the card off. The card's RAM ($C00000, 256 KB) is st_mem region 3; `st_vfb.v` mirrors every write to it as RGB565 into a 1280x1024 buffer (MegaST's scan-out needs its SDRAM path, absent here); `patches/megast-s14.patch` enables the card with BRAM_MEM = 2; the host needs `tools/s14_host.py` (alternative picture shown from its own buffer; needed for TRX 0.2.1 and 0.3.0-rc2, upstream fix proposed in Jondalar/TRX64U-MultiCore PR #220; drop the script once a TRX release has it).
- Release cleanup (S13, not done): remove overlay and the BRINGUP_GREY palette, add logo, LICENSING/PROVENANCE/CORES rows.

## Known issues
- Stuck key ("stuck s") after a menu visit/save; fixes tried across builds, state to re-verify on the board.
- TOS 2.06 left mouse button: no cause found in code.
- Host app hotkey poll pulses `lock_off`, causing shift-lock glitches; the X16 core's 20 ms left-SHIFT hold fix applies.
- Debug overlay and bring-up palette are still compiled in.
- Tied off: 8/14 MB STEroids, real floppy, dongles, serial/MIDI/printer.
TODO(user): review these against the latest board results.

## Workflow
Builds and sims run on a Linux box with Vivado 2024.1 and Verilator/iverilog; scripts `s0.sh`..`s14.sh`
are per-step and idempotent. Commits are small, one step each.

## Simulation reference hashes
`sim/reference/*.sha256` are SHA-256 lists of the simulated frames (S0 upstream baseline `s0_out*.sha256`,
S2 runs `s2_a..d.sha256`). `scripts/s2.sh` and `scripts/s3.sh` compare new runs against them; a run writes its own
`*.sha256` next to its output directory.
