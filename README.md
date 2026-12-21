# Atari ST / STe core for TRX64U-MultiCore

An Atari ST/STe (68000, MegaST-based: colour and mono video, YM2149, floppy A/B, two ACSI hard disks, MIDI IN from a USB
MIDI keyboard, the C64U's clock, IKBD keyboard/mouse/joystick) for the
[TRX64U-MultiCore](https://github.com/jondalar/TRX64U-MultiCore) host on the Commodore 64 Ultimate.
It is a large (flat) core: host and core are one bitstream. Credits: [CREDITS.md](CREDITS.md).

**Status: experimental, core id `atarist`.** Tested on a C64 Ultimate with TRX64U-MultiCore host **0.3.6** (build `e5b59089`):
EmuTOS and TOS boot, keyboard, mouse, joystick, colour and mono video, floppy read and write with write protect, two ACSI
hard disks (ICD PRO driver, booting from the hard disk, copying between the two), a USB MIDI keyboard (Alesis Q49) into the ST's
MIDI IN (notes, velocity, pitch bend, mod wheel, sustain), the date and time from the C64U's clock, the A/V port and the
menu at 60 Hz, "Video system" PAL / NTSC / PAL-60, Core program = Flash and = SD card. Not yet: 1.44 MB (HD) floppies
(720 KB images only). Please report bugs in [Issues](../../issues).

## Install
Download `atarist.cor` from the [latest release](../../releases/latest/download/atarist.cor) and put it in the cores folder of the host.

## Files you must supply
Put these on the stick in `roms/atarist/`; none are included or distributed here:
- **TOS image**, 192 KB or 256 KB, extension `.img` (for example EmuTOS, or a TOS you own).
- **IKBD ROM** (HD6301 firmware), 4096 bytes, named `ikbd.rom` (also `ikbd.bin`, `hd6301v1st.img`, `hd6301v1_st.img`, `ikbd.img`).
- Floppy images (`.st`, 720 KB) and hard disk images (`.hd` or `.img`).

## Use
- **Floppies:** DF0 / DF1 in the core menu (`.st`).
- **Hard disks:** HD0 = ACSI target 0, HD1 = ACSI target 1 (menu slots, or "Mount HD0/HD1" on a `.hd` / `.img` file). Any size
  below 4 GB; the image is read and written sector by sector, nothing is loaded into memory. A blank image:
  `dd if=/dev/zero of=st-hd.img bs=1M count=32`. Partition and format it with a hard disk driver on a floppy (ICD PRO: ICDBOOT.PRG,
  ICDFMT.PRG with verify 0, HDUTIL.PRG "Boot" makes it bootable; AHDI and HDDRIVER work the same way).
- **USB MIDI:** plug a class-compliant USB MIDI keyboard into the C64U after the core has started (or plug it in again): its notes
  arrive at the ST's MIDI IN at 31250 baud, as from a MIDI cable, for any ST MIDI program. MIDI OUT is not connected.
- **Clock:** the ST gets the C64U's date and time at every start and reset.
- **Video system** (menu): PAL 50 Hz, NTSC 60 Hz or PAL-60, for HDMI and the A/V port.

## Build
The scripts in `scripts/` build the core in a TRX64U-MultiCore **v0.3.6** checkout (`cores/atarist/`), not standalone; Vivado 2024.1,
about 45-65 min. They assume a MegaST checkout in `~/MegaST` (the pinned commit in CREDITS.md; the upstream machine sources are
not in this repository, `patches/` are applied to them) and this repository in `~/atarist-plan`:
`scripts/s18.sh branch` (branch atarist-0.3.6 from tag v0.3.6), `prep` (own RTL, MegaST patch, host copy and layer 2 derived from
the tree's Amiga 1200, app from `upstream/app`), `commit`, `build` (`build_core.sh atarist`), `pack` (links the core's own app
with `tools/sdk_core_app.sh` from the SDK package of the build and packs the `.cor` with `tools/pack_large_cor.sh`).
Benches (iverilog): `scripts/s16.sh bench` (MIDI), `scripts/s17.sh bench` (hard disks). See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Versioning
A release `vX.Y.Z` is built and tested against TRX64U-MultiCore host `X.Y.Z` and runs only on that host.

| Release | Host |
|---|---|
| v0.3.6 | 0.3.6 (first release: hard disks, USB MIDI IN, clock, 60 Hz A/V menu) |

## Provenance and checks
Upstream credits and what was changed: [NOTICE](NOTICE) and [PROVENANCE.md](PROVENANCE.md). `tools/check_no_roms.sh` checks that no
ROM content is in the tree (run it before every release).

## Licence
GPL v3, see [LICENSE](LICENSE).
