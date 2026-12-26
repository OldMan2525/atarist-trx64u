// The Atari ST core's registers as the application uses them, and its DDR2 window (S13 draft, 5 Dec 2026: the upstream app's header; the gateware's block is
// st_regs.v, cores/atarist/rtl). The registers are named by the driver table of the app (drvtab.h, made from the TOML A cores/atarist/app/gateware.toml); the offset the
// core's register interface (RegBind, CoreIo rd/wr) takes is the address in the table minus the address of the block "ident", which sits at the start of the core's
// window (byte registers, page 0). The DDR2 window is memory, not registers: its offsets stay here (AS_W_*). Every AS_* name and value is the one of the shared app's
// coreapp/cores/atarist_regs.h (checked by the work repo's tools/s13_regs_same.sh: all names, the same values).
#ifndef COREAPP_ATARIST_REGS_H
#define COREAPP_ATARIST_REGS_H

#include "drvtab.h"
#define AS_OFS(addr)    ((addr) - DRV_ident_ADDR)

#define AS_FEAT          AS_OFS(DRV_ident_features_ADDR)   // R 0x1F: b0 floppy dirty log, b1 audio KPIs, b2 catch-up KPI, b3 IKBD loader status, b4 frame writer registers
#define AS_CTRL          AS_OFS(DRV_machine_ctrl_ADDR)   // b0 HOLD (machine in reset; 1 after power-up: the app loads TOS, the IKBD ROM and the images, then writes 0)
#define AS_HOLD          DRV_machine_ctrl_hold_MASK
#define AS_MEM_CFG       AS_OFS(DRV_machine_mem_cfg_ADDR)   // [1:0] ST RAM 0 = 512 KB, 1 = 1 MB, 2 = 2 MB, 3 = 4 MB
#define AS_MACH_CFG      AS_OFS(DRV_machine_mach_cfg_ADDR)   // b0 STe, b1 Mega STe, b2 Blitter in ST mode, b3 SM124 mono monitor, b4 PSG stereo, b5 narrow border (default 1), b6 mono 60 Hz, b7 crop
#define AS_MACH_ST       DRV_machine_mach_cfg_ste_MASK
#define AS_MACH_BLITTER  DRV_machine_mach_cfg_blitter_MASK
#define AS_MACH_MONO     DRV_machine_mach_cfg_mono_MASK
#define AS_MACH_NARROW   DRV_machine_mach_cfg_narrow_MASK
#define AS_MACH_CROP     DRV_machine_mach_cfg_crop_MASK
#define AS_MISC_CFG      AS_OFS(DRV_machine_misc_cfg_ADDR)   // b0 the TOS is a 192 KB image (seen at $FC0000), b1 a cartridge image is in the window, b2 STe enhanced joystick ports, b3 Viking card
#define AS_MISC_TOS192   DRV_machine_misc_cfg_tos192_MASK    // written by the release hook (no setting owns this register: the size of the loaded file decides)
#define AS_FLOPPY_CFG    AS_OFS(DRV_machine_floppy_cfg_ADDR)   // b1:0 menu write protect, drive B / A (the image's own read-only flag is in the drive's RO register)
#define AS_KEY_CFG       AS_OFS(DRV_machine_key_cfg_ADDR)   // b0 keyboard layout 0 US / 1 UK (written at once, no commit)
#define AS_MOUSE_CFG     AS_OFS(DRV_machine_mouse_cfg_ADDR)   // b0 the registers' DY counts up (inverts Y), b1 invert X, b2 swap the buttons (no commit)
#define AS_JOY_CFG       AS_OFS(DRV_machine_joy_cfg_ADDR)   // b0 swap the host's joystick ports, b1 port 0 off (no commit)
#define AS_STATUS        AS_OFS(DRV_machine_status_ADDR)   // R b0 hold b1 running b2 PAUSED (Freeze) b3 IKBD ROM loaded b4 IKBD ROM blank b5 IKBD load timed out b6 IKBD held in reset b7 Viking picture
#define AS_MISC_VIKING   0x08u       // MISC_CFG b3: the Viking card (the setting's bit)
#define AS_ST_VIKING     DRV_machine_status_viking_MASK
#define AS_W_VIKRAM     0x900000u   // S14: the Viking card's RAM, 256 KB (st_mem VIK_BASE word 0x0C80000)
#define AS_VIK_RAM_BYTES 0x40000u
#define AS_W_VFB        0xA00000u   // S14: the Viking picture, 1280 x 1024 RGB565 = 0x280000 bytes, one buffer (st_vfb VB)
#define AS_ST_PAUSED     DRV_machine_status_paused_MASK
#define AS_ST_IKBD_OK    DRV_machine_status_ikbd_ok_MASK
#define AS_ST_IKBD_BLANK DRV_machine_status_ikbd_blank_MASK
#define AS_ST_IKBD_TO    DRV_machine_status_ikbd_to_MASK
#define AS_FRAMES        AS_OFS(DRV_machine_frames_ADDR)   // 16 bit little endian, frames reported by the frame writer
#define AS_FB_LATEST     AS_OFS(DRV_video_fb_latest_ADDR)   // b7 valid, b1:0 buffer
#define AS_FRAME_SEQ     AS_OFS(DRV_video_frame_seq_ADDR)
#define AS_FB_OVERRUNS   AS_OFS(DRV_video_fb_overruns_ADDR)   // 16 bit, lines the frame writer lost
#define AS_SHORT_LINES   AS_OFS(DRV_video_short_lines_ADDR)   // 16 bit
#define AS_IKBD_SUM      AS_OFS(DRV_ikbd_ikbd_sum_ADDR)   // 16 bit, byte sum of the IKBD ROM the core loaded
#define AS_STAT_SEL      AS_OFS(DRV_stat_stat_sel_ADDR)
#define AS_STAT_VAL      AS_OFS(DRV_stat_stat_val_ADDR)   // 32 bit little endian
#define AS_FB_BASE       AS_OFS(DRV_fb_fb_base_ADDR)   // 32 bit
#define AS_FB_STRIDE     AS_OFS(DRV_fb_fb_stride_ADDR)
#define AS_FLOPPY_MOUNT  AS_OFS(DRV_floppy_mount_ADDR)   // + 0x10 * drive: b0 present, any write announces the drive again to the TOS
#define AS_FLOPPY_RO     AS_OFS(DRV_floppy_ro_ADDR)   // + 0x10 * drive: b0 read only (written before MOUNT)
#define AS_FLOPPY_SIZE   AS_OFS(DRV_floppy_size_ADDR)   // + 0x10 * drive: 32 bit little endian, the image size in bytes (written before MOUNT; 0 = the core reads the BPB)
#define AS_MOUSE_DX      AS_OFS(DRV_mouse_dx_ADDR)
#define AS_MOUSE_DY      AS_OFS(DRV_mouse_dy_ADDR)   // this write sends the pair
#define AS_MOUSE_BTN     AS_OFS(DRV_mouse_btn_ADDR)
#define AS_VMODE         AS_OFS(DRV_vsys_vmode_ADDR)   // S18: b0 1 = the idle raster at 60 Hz (501 x 263), 0 = 50 Hz (504 x 312)
// S17: the ACSI hard disks (st_regs 180+8u MOUNT/SIZE, 1A0 mailbox) and the staging sector (st_hdd STAGE_W: window byte 0x980000)
#define AS_RTC           0x1B0   // S19: 8 bytes, MegaST's rtc[63:0] (BCD s, min, h, day, month, year, weekday, 0x40)
#define AS_RTC_LOAD      0x1B8   // S19: any write: rtc[64] toggles, MegaST takes the time
#define AS_HD_MOUNT      0x180
#define AS_MBOX_STATUS   0x1A0
#define AS_MBOX_LBA      0x1A4
#define AS_MBOX_DONE     0x1A8
#define AS_W_STAGE       0x980000u
#define AS_MIDI_TX       AS_OFS(DRV_midi_tx_ADDR)   // S16: W one MIDI byte to the ST's MIDI IN, R free FIFO slots 0..64
#define AS_MIDI_RX_ST    AS_OFS(DRV_midi_rx_status_ADDR)   // S20: b0 a byte of the ST's MIDI OUT is there, b1 bytes were lost (write 0x02 clears)
#define AS_MIDI_RX       AS_OFS(DRV_midi_rx_data_ADDR)     // S20: the oldest byte
#define AS_MIDI_RX_POP   AS_OFS(DRV_midi_rx_pop_ADDR)      // S20: any write takes it out
#define AS_DLOG_STATUS   AS_OFS(DRV_dlog_status_ADDR)   // b0 not empty, b1 overflow (write 0x02 clears)
#define AS_DLOG_TRACK    AS_OFS(DRV_dlog_track_ADDR)
#define AS_DLOG_DRIVE    AS_OFS(DRV_dlog_drive_ADDR)
#define AS_DLOG_POP      AS_OFS(DRV_dlog_pop_ADDR)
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
