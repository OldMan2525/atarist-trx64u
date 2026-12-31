# Atari ST / STe core for TRX64U-MultiCore

An Atari ST/STe (68000, MegaST-based: colour and mono video, YM2149, floppy A/B, the Viking 1280 x 1024 card, two ACSI hard disks, MIDI IN and OUT over
USB, the C64U's clock, IKBD keyboard/mouse/joystick) for the
[TRX64U-MultiCore](https://github.com/jondalar/TRX64U-MultiCore) host on the Commodore 64 Ultimate.
It is a large (flat) core: host and core are one bitstream. Credits: [CREDITS.md](CREDITS.md).

**Status: experimental, core id `atarist`.** v0.4.0 is built for host **0.4.0**, with the same machine as v0.3.8.1 and a new menu app; on a C64 Ultimate (XC7A50T, 2026-12-30) uEmacs runs from a hard disk image on the Viking screen. The XC7A100T file runs on real hardware too (2026-12-31), the same as the other one.
Tested on a C64 Ultimate with TRX64U-MultiCore host **0.3.8**: v0.3.8.1 (build
`c82b1129`) corrects the keyboard and MIDI IN and passed its test on the C64U. Tested with v0.3.8 (build `980d7218`): the Viking card's 1280 x 1024 screen from repeated cold starts and resets, the menu over it, and the normal ST screen. Tested with
v0.3.6 (build `e5b59089`), not all of it repeated since: EmuTOS and TOS boot, keyboard, mouse, joystick, colour and mono video, floppy read and write with write protect, two ACSI
hard disks (ICD PRO driver, booting from the hard disk, copying between the two), a USB MIDI keyboard (Alesis Q49) into the ST's
MIDI IN (notes, velocity, pitch bend, mod wheel, sustain), the date and time from the C64U's clock, the A/V port and the
menu at 60 Hz, "Video system" PAL / NTSC / PAL-60, Core program = Flash and = SD card. USB MIDI OUT is new and has
only been simulated: reports are welcome. If a key still goes on repeating by itself in some program,
please report which one. Not yet:
1.44 MB (HD) floppies (720 KB images only). Please report bugs in [Issues](../../issues).

## Install
Download the file for your FPGA from the [latest release](../../releases/latest): `atarist.cor` for the XC7A50T (C64 Ultimate) or `atarist_100T.cor` for the XC7A100T (the host refuses the other one), and put it as `atarist.cor` in the cores folder of the host.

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
  arrive at the ST's MIDI IN at 31250 baud, as from a MIDI cable, for any ST MIDI program. The ST's MIDI OUT
  goes to every class-compliant USB MIDI device that has an output (a USB MIDI interface, a USB synthesizer); simulated only so far.
- **Viking 1280 x 1024 (mono):** "Viking card" on (at the next reset), Mono, EmuTOS 192K and `mist_vhi.prg` in the AUTO folder. Sharpest at
  1080p, or full screen with the menu's 1280 x 1024 picture mode.
- **Clock:** the ST gets the C64U's date and time at every start and reset.
- **Video system** (menu): PAL 50 Hz, NTSC 60 Hz or PAL-60, for HDMI and the A/V port.

## Build
The scripts in `scripts/` build the core in a TRX64U-MultiCore **v0.4.0** checkout (`cores/atarist/`), not standalone; Vivado 2024.1,
about 45-90 min. One script does it in a build tree of its own (`~/trx-atarist-040`):
`bash scripts/v0400.sh all` = `tree` (MultiCore v0.4.0 plus `cores/atarist`, made by `tools/gen_tree.py` from this repository, MegaST at the pinned
commit and the Amiga 1200 host copy of the tag v0.3.7, compared with `upstream/tree.sha256`), `app` (links the app with SDK 0.10.0), `build` (the XC7A100T bitstream with the
tree's own `ci/` lane; the XC7A50T's comes out of the released v0.3.10 file, its gateware is unchanged) and `pack` (both `.cor` files). It clones over SSH; for HTTPS set
`UP=https://github.com/Jondalar/TRX64U-MultiCore MUP=https://github.com/freemchr/MegaST`.
Benches: `scripts/v0400.sh bench` (Viking, MIDI IN and OUT, keyboard under load, the whole core), `scripts/s16.sh bench` (MIDI IN), `scripts/s17.sh bench` (hard disks).
See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Versioning
A release `vX.Y.Z` is built against TRX64U-MultiCore host `X.Y.Z` and runs only on that host. A fourth number is a later build of the core for the
same host (the menu shows the host's three numbers).

| Release | Host |
|---|---|
| v0.4.0 | 0.4.0 (app on SDK 0.10.0, first file for the XC7A100T; the machine is unchanged) |
| v0.3.10 | 0.3.10 (app on SDK 0.9.0, `Reset` and `Restart Core` in F1; the machine is unchanged) |
| v0.3.8.1 | 0.3.8 (keyboard and MIDI IN bytes no longer damaged under load) |
| v0.3.8 | 0.3.8 (Viking fixed and in full width, USB MIDI OUT) |
| v0.3.6 | 0.3.6 (first release: hard disks, USB MIDI IN, clock, 60 Hz A/V menu) |

## Provenance and checks
Upstream credits and what was changed: [NOTICE](NOTICE) and [PROVENANCE.md](PROVENANCE.md). `tools/check_no_roms.sh` checks that no
ROM content is in the tree (run it before every release).

## Licence
GPL v3, see [LICENSE](LICENSE).
