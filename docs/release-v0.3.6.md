First release of the Atari ST / STe core (MegaST, 68000) for TRX64U-MultiCore. **Runs on host 0.3.6 only.** Core id `atarist`, experimental.

New compared with the 0.2.x test builds:
- Two ACSI hard disks (HD0 = target 0, HD1 = target 1), `.hd` / `.img` images of any size below 4 GB, served sector by sector.
- USB MIDI keyboard into the ST's MIDI IN (class-compliant devices; tested with an Alesis Q49).
- The ST's clock gets the C64U's date and time at every start and reset.
- Video system PAL / NTSC / PAL-60; the A/V port and the menu at 60 Hz, menu not cut.
- The debug overlay is gone.

Tested on a C64 Ultimate (build e5b59089): EmuTOS/TOS, keyboard, mouse, joystick, floppy read/write and write protect, both hard
disks (ICD PRO, boot from HD), USB MIDI, clock, A/V and HDMI at 50/60 Hz, Core program = Flash and = SD card.
Known limits: 720 KB floppies only (1.44 MB planned); no MIDI OUT.

You supply the TOS image and the IKBD ROM (see README). Asset: `atarist.cor` (+ `SHA256SUMS`).
