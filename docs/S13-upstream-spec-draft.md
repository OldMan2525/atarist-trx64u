# T<NN> — The Atari ST/STe (MegaST, 68000) runs as a large core of TRX64U-MultiCore with its own app, in a TRX release (0.3.0 or 0.4.0)

**Status:** DRAFT (2026-12-05), written in the ST work repo (OldMan2525/atarist-trx64u-dev) for the upstream PR; becomes PROPOSED when Alex gives it a number.
**Repo:** TRX64U-MultiCore — `cores/atarist/` (RTL, mono build, app), one host-side fix in `coreapp/src/video.cc` (PR #220) and one generic SDK addition (WindowMediaSpec `ro_reg`/`size_reg`, branch `sdk-winslot-ro-size`), nothing else in shared code.
**Number:** T<NN> (registry: the table in `TODO.md`; Alex assigns it).
**Origin:** OldMan2525, port of MegaST (the MEGA65 Atari ST core, itself derived from MiSTer's AtariST) to the C64U, built and board-tested on a TRX 0.2.x tree
(release repo OldMan2525/atarist-trx64u, build `a2a4013d`, 26 Nov 2026). The user, 5 Dec 2026: "ST will get pushed to a 0.3.0 or 0.4.0 release."
**Depends on:** PR #220 (T194 D7: an alternative picture that is a frame buffer is shown from its own buffer and window) for the Viking card; T239.3 (the app SDK), T213.3 (the A1200's
own app: the model for a large core's app), T97 5.14 / T115 §7 (large cores as `.cfw`).
**Milestone:** M3 (a new core; Alex decides).

---

## §1 The problem

The ST core exists and works on the board, but in the shape of TRX 0.2.x: its app is a per-core file in the shared core app (`coreapp/cores/atarist.cc`, `atarist_regs.h`,
a row in `table.cc`), its build is a work-repo script that patches MegaST into a branch of the TRX tree (`scripts/s9.sh prep`, `tools/s9_fold.py`), and the host needs a
three-line fix applied by script (`tools/s14_host.py`). Upstream `integration` forbids new per-core C in `coreapp/` (T192 D24, `tools/check_d24.py`), builds cores by lanes
from their descriptors, and gives every core its own app on the SDK (T239.3 D55, T239.5 D13 / D15). So the core cannot be offered as it is.

- **P1 Sources in the tree.** MegaST's RTL (the `CORE/` part the build reads) with our four patches (`patches/megast-s2/s4/s9/s14.patch`, folded by `tools/s9_fold.py`:
  22 hunks on `atarist_m65.sv` and the ikbd / RAM files), and our glue (`rtl/st_*.v`: st_core, st_mem, st_ce, st_eport, st_pixw, st_vfb, st_fdd, st_fdwp, st_keys,
  st_joy, st_mouse, st_audio, st_regs, st_ikbd_ce, st_afifo_rr, ikbd_rom_ld, layer2_atarist). Where the patched copy lives (`cores/atarist/gen/` as atari800's, or a
  patch applied at build time), and the licence / provenance rows (MegaST's licence, MiSTer's GPL parts, the TG68K / fx68k CPU).
- **P2 The build.** A large (flat) core like the A1200: `cores/atarist/mono/core.toml` (`delivery = "cfw"`), `mono/build.sh`, `build_mono.tcl` (ours: `trx/mono/`), a
  copy of the host in `mono/host`. Timing on the 0.2.x host: WNS +0.074 ns (build 9/10); the 0.3.0 host differs and is the real risk.
- **P3 The app on the SDK.** `cores/atarist/app/`: `sdk.toml` (TOML B: library `atarist` = `atarist.cc`, `atarist_regs.h`, `hk_defaults.h` copy; needs: newdisk? pad?
  media windows), `gateware.toml` (TOML A: the register block of `rtl/st_regs.v`, ID word, CTRL / MACH / MEM / MISC / FLOPPY / MOUSE / KEYS / STATUS / FB / STAT pages,
  checked by `tools/toml_a_list.py`), `desc.toml` (record 6), `ue2emu.toml` (step 12), `tests/units.sh` (our `tests/test_atarist.cc` and goldens moved by
  `tools/tests_to_core.py`), register names through `drvtab.h` instead of literals (`rtl_check.py lint-src`).
- **P4 ROMs.** TOS / EmuTOS and the IKBD (HD6301) ROM are never in the tree or a `.cor`: the app loads them from the stick (`IKBD_EXT_LOAD`, the ROM window at
  0xA00000-0xA3FFFF of the core's DDR2 window); the core's `roms` list names them; the app refuses to start without TOS (as today).
- **P5 The host fix.** PR #220 (merged or not by the release): without it the Viking card's picture shows the ST's buffer.
- **P5b The window-slot addition.** The ST's fdc1772 takes the disk geometry from the image size and needs the read-only flag before the mount is announced; `WindowMediaSpec` gets optional trailing `ro_reg`, `size_reg` (0 = none), written before the mount and at `win_reannounce`, and section 15 of the description record takes them as two optional words (17 instead of 15; records without them unchanged). Branch `sdk-winslot-ro-size` (4a2b1f8, da110b2): `test_winslot_ro`, descsec, test_descrec.py.
- **P6 Known limits to state, not to fix here.** microEmacs keeps repeating a key held across a disk access (WordPerfect does not; parked); the case LED shows shift
  lock green (host behaviour); TOS 1.02 bombs in mono; Border = Hidden is 40 dots off (MegaST's `pix_active` leads the shifter).

## §2 Scenarios

| # | Solves | Scenario | Test | Where |
|---|---|---|---|---|
| S1 | P1 | The tree builds the core from `cores/atarist` alone (no work-repo script): the patched MegaST equals today's `st_src` (hash of the 22-hunk result) | `tools/core_toml.py sources`; a diff against the work repo's `s12.sh patchtest` tree | builder |
| S2 | P2 | The flat bitstream routes, WNS >= 0, LUT / BRAM within the XC7A50T | Vivado `timing.rpt` / utilization of `mono/build.sh` | builder (large lane) |
| S3 | P3 | The app links from the SDK alone; `toml_a_list.py check atarist` is green; `check_d24.py` green; the units of `tests/units.sh` pass | matrix steps 1-10 of the lane | CI |
| S4 | P3 | The app starts in ue2emu with the core's profile | matrix step 12 | CI |
| S5 | P4 | No ROM in the tree, the CI package or the `.cor` | the package's ROM check | CI |
| S6 | P1-P4 | EmuTOS 1.4 (192K and 256K), TOS 1.04, TOS 2.06 [a] boot to the desktop; colour low / medium, mono 71 Hz | board, photos (the work repo's S11/S12 tables) | board |
| S7 | P1-P4 | Keyboard (UK / US tables, shift lock with the S15 filter, Help = shift + pound), USB mouse, joystick in C64U port 1/2, floppy read / write-back / swap in the menu / live write protect | board | board |
| S8 | P5 | Viking card On (Mono, EmuTOS 192K, `mist_vhi.prg`): the 1280 x 1024 desktop centred, windows to every edge; Off: the ST picture back | board (as build a2a4013d with `tools/s14_host.py`) | board |
| S9 | P2 | Menu (hotkey or button) and back: no stuck key, page D 'ticks lost' 0 (the Freeze fix: `st_ce.freeze`, `st_ikbd_ce.hold`) | bench `sim/s12/tb_ikpause.v` + board | bench + board |

## §3 Decision (proposed)

- Follow the A1200 (T213.3) file by file: `cores/atarist/{rtl,mono,app,logo,sim}`, `mono/core.toml` as its descriptor, `app/` from day one (a new core starts in its own app,
  core-move §8: "A new core adds no line to a shared test file").
- MegaST: a patched copy under `cores/atarist/gen/` (as atari800's `gen/`), with the four patches kept next to it so the copy can be regenerated; PROVENANCE rows.
- The benches that guard the glue (s3 st_mem, s5 clocks, s7 keys / mouse / audio, s8 floppy, s12 ikpause / kdelay / fdwp, s14 vfb, s15 shlk) go to `cores/atarist/sim/`
  as tier-2 benches (nightly), not into the push pipeline (CLAUDE.md: benches are not in the push pipeline).
- The debug overlay (`st_pixw` OVERLAY) and the grey palette 0 (BRINGUP_GREY) are off in the release (parameters, no logic).

## §4 Out (to decide with Alex before the merge)

- A DFX (partial) build of the ST: not possible in pb_l2 (the core is large), as the A1200.
- The Viking card's own scan-out (`viking.v`, needs MegaST's SDRAM path): replaced by `st_vfb` (mirrored writes).
- STe "steroids", Cubase dongle, MIDI, hard disk (ACSI / IDE): not ported.

## §5 While building

(empty)
