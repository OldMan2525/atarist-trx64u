# Credits

This repository holds the TRX64U glue and patches for the Atari ST/STe core. The upstream tree is not
vendored; scripts fetch it at pinned commits and apply `patches/`.

## Upstream projects
- **MegaST** (MEGA65 Atari ST core), pin `6ad2928967a7c5349135927428ba2a7176c89cdd`. Licence: GPL v3.
- **AtariST_MiSTer** (MiSTer-devel), `426ef87`, which MegaST is based on. GPL v2 or later.
  The Atari ST/STe machine: GST MCU/shifter, MFP, YM2149, fdc1772, Blitter, HD6301 IKBD and others
  (see the headers of the upstream files for individual authors).
- **fx68k** (Jorge Cwik): cycle-exact MC68000. Has its own LICENSE upstream.
- **TRX64U-MultiCore** (Alex / Jondalar): the host the core runs on.

The files in `patches/` contain context lines of the upstream sources and are covered by their licences.

## This repository
- TRX64U glue (DDR2 memory cache and stall adapter, pixel/frame writer, keys, mouse, joystick, floppy, audio,
  IKBD ROM loader), the core app, scripts, benches: OldMan2525, with Claude (Anthropic) as coding assistant.

## Licence
GPL v3 (see `LICENSE`), matching MegaST (decision D8).
TODO(user): the scan lists "jotego/others" for credits but PLAN.md names only the projects above;
add any further upstream authors you want named.
