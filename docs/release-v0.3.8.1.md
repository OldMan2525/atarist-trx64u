Atari ST / STe core (MegaST, 68000) for TRX64U-MultiCore. **For host 0.3.8.** Core id `atarist`, experimental. Replaces v0.3.8.

## Fixed
- **Keyboard:** in some programs a key went on repeating until RUN/STOP was pressed. The keyboard processor ran on a clock of its own; after heavy memory work the ST caught up slightly too fast and bytes from the keyboard were damaged, so a key's release could get lost. Both now share the ST's clock, as on a real ST.
- **USB MIDI IN:** the same fault could damage or lose MIDI bytes under load, or when the menu was opened while playing.

Everything else is as in v0.3.8 (Viking 1280 x 1024 fixed and in full width, USB MIDI OUT).

## Tested
Build c82b1129 passed its test on a C64 Ultimate. In simulation of the whole core with a memory-heavy program, no keyboard byte is damaged any more. If a key still repeats by itself somewhere, please report the program.

## Known limits
- 720 KB floppies only (1.44 MB planned).
- USB MIDI OUT is simulated only, not yet tried with real hardware: please report.

You supply the TOS image and the IKBD ROM (see README). The menu shows the version as 0.3.8. Asset: `atarist.cor` (+ `SHA256SUMS`).
sha256 of `atarist.cor`: `7f709e51a85b0da844fc7fa85b35e94dd8703545de6b8c7fda194e7223a7d626`
