Atari ST / STe core (MegaST, 68000) for TRX64U-MultiCore. **For host 0.3.8.** Core id `atarist`, experimental.

## Fixed
- **Viking 1280 x 1024:** the screen no longer comes up corrupted. A page flip still pending for the ST's own picture could put the display on the wrong buffer until the next reset.
- **Viking, full width:** all 1280 columns are shown. Before, the right 320 were missing and the rest was stretched.
- **Viking:** no pixel can be lost any more while the memory is busy.

## New
- **USB MIDI OUT:** the ST's MIDI OUT goes to class-compliant USB MIDI devices that have an output. Simulated only, not yet tried with real hardware: please report.
- 1280 x 1024 is in the menu's picture mode list.
- The hard disks identify themselves as "C64U".
- Built with SDK 0.8.1.

## Tested
On a C64 Ultimate (build 980d7218): the Viking screen from repeated cold starts and resets, the menu over it, and the normal ST screen.

## Known limits
- In some programs a key can go on repeating until RUN/STOP is pressed. This is being looked at next.
- 720 KB floppies only (1.44 MB planned).

You supply the TOS image and the IKBD ROM (see README). Asset: `atarist.cor` (+ `SHA256SUMS`).
sha256 of `atarist.cor`: `81f5b7ff5ab0992853330789545edb09da41177b1ec6d80e5cd03921728d918d`
