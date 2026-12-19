// The Atari ST core's register block and DDR2 window (rtl/st_regs.v of the work repo, cores/atarist/rtl/st_regs.v in the TRX tree; S9).
// Byte registers at the core window (page 0). The numbers are the header of st_regs.v; tests/coreapp/test_atarist.cc compares them with it.
#ifndef COREAPP_ATARIST_REGS_H
#define COREAPP_ATARIST_REGS_H

#define AS_FEAT         0x00C   // R 0x1F: b0 floppy dirty log, b1 audio KPIs, b2 catch-up KPI, b3 IKBD loader status, b4 frame writer registers
#define AS_CTRL         0x0A0   // b0 HOLD (machine in reset; 1 after power-up: the app loads TOS, the IKBD ROM and the images, then writes 0)
#define AS_HOLD         0x01
#define AS_MEM_CFG      0x0A1   // [1:0] ST RAM 0 = 512 KB, 1 = 1 MB, 2 = 2 MB, 3 = 4 MB
#define AS_MACH_CFG     0x0A2   // b0 STe, b1 Mega STe, b2 Blitter in ST mode, b3 SM124 mono monitor, b4 PSG stereo, b5 narrow border (default 1), b6 mono 60 Hz, b7 crop
#define AS_MACH_ST      0x01
#define AS_MACH_BLITTER 0x04
#define AS_MACH_MONO    0x08
#define AS_MACH_NARROW  0x20
#define AS_MACH_CROP    0x80
#define AS_MISC_CFG     0x0A3   // b0 the TOS is a 192 KB image (seen at $FC0000), b1 a cartridge image is in the window, b2 STe enhanced joystick ports, b3 Viking card
#define AS_MISC_TOS192  0x01    // written by the release hook (no setting owns this register: the size of the loaded file decides)
#define AS_FLOPPY_CFG   0x0A4   // b1:0 menu write protect, drive B / A (the image's own read-only flag is in the drive's RO register)
#define AS_KEY_CFG      0x0A5   // b0 keyboard layout 0 US / 1 UK (written at once, no commit)
#define AS_MOUSE_CFG    0x0A6   // b0 the registers' DY counts up (inverts Y), b1 invert X, b2 swap the buttons (no commit)
#define AS_JOY_CFG      0x0A7   // b0 swap the host's joystick ports, b1 port 0 off (no commit)
#define AS_STATUS       0x0A8   // R b0 hold b1 running b2 PAUSED (Freeze) b3 IKBD ROM loaded b4 IKBD ROM blank b5 IKBD load timed out b6 IKBD held in reset b7 Viking picture
#define AS_ST_VIKING    0x80
#define AS_W_VIKRAM     0x900000u   // S14: the Viking card's RAM, 256 KB (st_mem VIK_BASE word 0x0C80000)
#define AS_W_VFB        0xA00000u   // S14: the Viking picture, 1280 x 1024 RGB565 = 0x280000 bytes, one buffer (st_vfb VB)
#define AS_ST_PAUSED    0x04
#define AS_ST_IKBD_OK   0x08
#define AS_ST_IKBD_BLANK 0x10
#define AS_ST_IKBD_TO   0x20
#define AS_FRAMES       0x0AA   // 16 bit little endian, frames reported by the frame writer
#define AS_FB_LATEST    0x0AC   // b7 valid, b1:0 buffer
#define AS_FRAME_SEQ    0x0AF
#define AS_FB_OVERRUNS  0x0B0   // 16 bit, lines the frame writer lost
#define AS_SHORT_LINES  0x0B2   // 16 bit
#define AS_IKBD_SUM     0x0B4   // 16 bit, byte sum of the IKBD ROM the core loaded
#define AS_STAT_SEL     0x0B8
#define AS_STAT_VAL     0x0BC   // 32 bit little endian
#define AS_FB_BASE      0x0D0   // 32 bit
#define AS_FB_STRIDE    0x0D4
#define AS_FLOPPY_MOUNT 0x100   // + 0x10 * drive: b0 present, any write announces the drive again to the TOS
#define AS_FLOPPY_RO    0x101   // + 0x10 * drive: b0 read only (written before MOUNT)
#define AS_FLOPPY_SIZE  0x104   // + 0x10 * drive: 32 bit little endian, the image size in bytes (written before MOUNT; 0 = the core reads the BPB)
#define AS_MOUSE_DX     0x1C0
#define AS_MOUSE_DY     0x1C1   // this write sends the pair
#define AS_MOUSE_BTN    0x1C2
#define AS_MIDI_TX      0x1D0   /* S16: W one MIDI byte to the ST's MIDI IN, R free FIFO slots 0..64 */
#define AS_DLOG_STATUS  0x1F0   // b0 not empty, b1 overflow (write 0x02 clears)
#define AS_DLOG_TRACK   0x1F1
#define AS_DLOG_DRIVE   0x1F2
#define AS_DLOG_POP     0x1F3

// the DDR2 window: offsets from 0x01000000 (rtl/st_mem.v: ST RAM, TOS, cartridge; rtl/ikbd_rom_ld.v; rtl/st_fdd.v; rtl/st_pixw.v defaults)
#define AS_W_RAM        0x000000u   // ST RAM 0 .. 4 MB (st_mem BASE word 0x0800000)
#define AS_W_TOS        0x400000u   // TOS, 192 or 256 KB, stored at $E00000 (st_mem TOS_BASE word 0x0A00000 = byte 0x1400000)
#define AS_W_CART       0x440000u   // cartridge, 128 KB at $FA0000 (not used by the app yet)
#define AS_W_IKBD       0x460000u   // IKBD ROM, 4 KB (ikbd_rom_ld IKBD_BASE word 0x0A30000 = byte 0x1460000)
#define AS_W_FB         0x500000u   // four buffers 0x80000 apart (the registers' reset values FB_BASE 0x01500000, FB_STRIDE 0x00080000)
#define AS_FB_STRIDE_BYTES 0x80000u
#define AS_W_DF0        0x700000u   // DF0, DF1 one MiB further (st_fdd: word 0x0B80000 = byte 0x1700000)
#define AS_DF_STRIDE    0x100000u
#define AS_ST_IMAGE_MAX 901120u     // 160 tracks of 11 sectors: the dirty log's reach (st_fdd)
#define AS_TRACK_BYTES  5632u       // 11 sectors * 512
#define AS_TRACKS       160
#define AS_TOS192_BYTES 196608u
#define AS_TOS256_BYTES 262144u
#define AS_IKBD_BYTES   4096u

#endif
