// The Atari ST / STe descriptor (PLAN.md S10): MegaST's atarist_m65 (fx68k 68000, GST MCU and shifter, MFP, YM2149, fdc1772, Blitter, HD6301 IKBD) as a
// large core. Written the 0.2.0 way, as coreapp/cores/amiga.cc: what the machine needs is a record the base serves, and the file holds the register
// map and the values. TOS is a rom_set (romset.h), the IKBD ROM a plain ROM, DF0/DF1 window slots with a dirty log (winslot.h), the mouse a sink
// (mousesink.h), the settings bits of register bytes (regset.h). Records only, so they can become a menu.toml and a small .u2a library (T239.3).
//
// Start (PLAN.md S9): the core powers up held (CTRL.HOLD = 1). The application puts TOS, the IKBD ROM and the images into the DDR2 window, writes the
// settings, then the release hook writes MISC_CFG (is TOS a 192 KB image) and CTRL = 0: that starts the core's copy of the IKBD ROM into the HD6301
// and lets the machine run. The picture is always 640 x 400 RGB565 in four buffers (colour is line doubled by the frame writer, PLAN.md S6).
#include "ctx.h"
#include "memops.h"
#include "cores.h"
#include "boot.h"
#include "engines.h"
#include "winslot.h"
#include "romset.h"
#include "mousesink.h"
#include "atarist_regs.h"
#include "hk_defaults.h"
#include "regset.h"
#include "video.h"
#include "usb_midi.h"      // S16: USB MIDI keyboard -> the ST's MIDI IN
#include <stdio.h>
#include <string.h>

// ---- settings --------------------------------------------------------------------------------------------------------------------------
static const char *const ram_names[]    = { "512K", "1M", "2M", "4M" };
static const char *const machine_names[] = { "ST", "STe" };
static const char *const screen_names[] = { "Colour", "Mono" };
static const char *const off_on[]       = { "Off", "On" };
static const char *const no_yes[]       = { "No", "Yes" };
static const char *const border_names[] = { "Narrow", "Wide", "Hidden" };
static const char *const layout_names[] = { "US", "UK" };
static const char *const joy_names[]    = { "Normal", "Swapped" };
static const char *const port0_names[]  = { "On", "Off" };
static const char *const dir_names[]    = { "Normal", "Inverted" };
static const char *const btn_names[]    = { "Normal", "Swapped" };
static const char *const led_names[]    = { "On", "Off" };
static const char *const mouse_sens_names[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16" };
static const char *const mouse_acc_names[]  = { "Off", "Adaptive" };
static const uint8_t border_bytes[]     = { AS_MACH_NARROW, 0x00, AS_MACH_NARROW | AS_MACH_CROP };   // narrow, wide, hidden (narrow + crop)
static const uint8_t wp_bytes[]         = { 0x00, 0x03 };                                           // both drives
static const uint8_t port0_bytes[]      = { 0x00, 0x02 };

static const RegBind b_ram    = { AS_MEM_CFG, 0, 3, 0 };
static const RegBind b_mach   = { AS_MACH_CFG, 0, 1, 0 };                   // b0 STe
static const RegBind b_blit   = { AS_MACH_CFG, 2, 1, 0 };
static const RegBind b_mono   = { AS_MACH_CFG, 3, 1, 0 };
static const RegBind b_border = { AS_MACH_CFG, 0, 0xA0, border_bytes };     // b5 narrow, b7 crop
static const RegBind b_fwp    = { AS_FLOPPY_CFG, 0, 3, wp_bytes };
static const RegBind b_key    = { AS_KEY_CFG, 0, 1, 0 };
static const RegBind b_joy    = { AS_JOY_CFG, 0, 1, 0 };
static const RegBind b_port0  = { AS_JOY_CFG, 0, 2, port0_bytes };
static const RegBind b_my     = { AS_MOUSE_CFG, 0, 1, 0 };
static const RegBind b_mx     = { AS_MOUSE_CFG, 1, 1, 0 };
static const RegBind b_mbtn   = { AS_MOUSE_CFG, 2, 1, 0 };
static const RegBind b_vik    = { AS_MISC_CFG, 3, 1, 0 };                   // S14: the Viking card (the release hook keeps it)
// MISC_CFG b0 (TOS is 192 KB) follows the file that was loaded, so the release hook writes the register; its other bits are the settings' (S14: b3).

static const char *const TOS_KEY = "TOS file (at reload)";

// ---- ROMs ------------------------------------------------------------------------------------------------------------------------------
// TOS: a rom_set of ".img" files of 192 or 256 KB, Auto = the first by name; stored at the window offset the gateware reads (AS_W_TOS).
static int tos_version(const uint8_t *head, int len, uint16_t *ver, uint16_t *rev)
{
    if (len < 4 || head[0] != 0x60) {                    // a TOS starts with a BRA.S
        return 0;
    }
    *ver = head[2];                                      // 0x0104 = TOS 1.04, 0x0206 = 2.06 (EmuTOS has its own numbers)
    *rev = (uint16_t)((head[3] >> 4) * 10 + (head[3] & 15));
    return 1;
}

static ROMSET_LABELS(g_labels, "Auto (first file)");
static const RomSetSpec tos_set = {
    "TOS", ".img", { AS_TOS192_BYTES, AS_TOS256_BYTES, 0 }, "192K or 256K", "etos192uk.img", ROMSET_MAX, TOS_KEY, &g_labels, "Auto (first file)", 0,
    tos_version, 0, 4, AS_W_TOS, 0, 0, AS_W_TOS,         // the machine's RAM [0, AS_W_TOS) is cleared at a cold start
};

// The IKBD (HD6301) ROM, 4 KB: a plain ROM; the core copies it from the window into its block RAM when HOLD falls.
static const RomSpec roms[] = {
    { "IKBD ROM", { "ikbd.rom", "ikbd.bin", "hd6301v1st.img", "hd6301v1_st.img", "ikbd.img", 0 }, { AS_IKBD_BYTES, 0 }, true, 0, "atarist.put_ikbd", 0, false },
};

static int op_put_ikbd(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    static uint8_t back[AS_IKBD_BYTES];
    if (a.len(0) != AS_IKBD_BYTES) {
        snprintf(o.msg, o.msglen, "IKBD ROM: %u bytes, %u expected", (unsigned)a.len(0), (unsigned)AS_IKBD_BYTES);
        return OPE_FAILED;
    }
    c->io->ddr_write(AS_W_IKBD, a.p(0), AS_IKBD_BYTES);
    c->io->ddr_read(AS_W_IKBD, back, AS_IKBD_BYTES);
    if (memcmp(back, a.p(0), AS_IKBD_BYTES) != 0) {
        snprintf(o.msg, o.msglen, "IKBD ROM: the core's memory did not take it (read-back differs)");
        return OPE_FAILED;
    }
    return OPE_OK;
}
static const ArgSpec rom_arg[] = { ARG_BLOB("data") };

// ---- media -----------------------------------------------------------------------------------------------------------------------------
// DF0 and DF1 are raw .st images in window slots a MiB apart. The base writes the image's size and read-only flag into the drive's registers before it
// announces the mount (WindowMediaSpec::ro_reg, size_reg), and again at every hold (win_reannounce); the dirty log is st_fdd's, 11 sectors a track.
static const WindowMediaSpec floppies = {
    "DF", 2, AS_W_DF0, AS_DF_STRIDE, AS_ST_IMAGE_MAX, AS_FLOPPY_MOUNT, 0x10, AS_TRACK_BYTES, AS_TRACKS,
    AS_DLOG_STATUS, AS_DLOG_TRACK, AS_DLOG_DRIVE, AS_DLOG_POP, 1000, 5000, AS_FLOPPY_RO, AS_FLOPPY_SIZE,
};

// The mouse: the Amiga's record with the same registers (the pacing and the Y sign are st_mouse's, PLAN.md S7).
static const MouseSinkSpec mouse = { AS_MOUSE_DX, AS_MOUSE_DY, AS_MOUSE_BTN, 4000, 127, 2, MOUSE_COUNTERS };

static const OpBind df0[] = { B_INT("slot", 0) }, df1[] = { B_INT("slot", 1) };
static const OpBind mdf0[] = { B_FILE("path"), B_INT("slot", 0) }, mdf1[] = { B_FILE("path"), B_INT("slot", 1) };
static const OpBind rdf0[] = { B_FILE("path") };

static const Task tasks[] = {
    { "Reset",             "machine.cold_reset",  0, 0, true },      // reloads TOS when the choice names another file
    { "Reload TOS, Reset", "machine.reload_roms", 0, 0, true },
    { "Eject DF0", "window.eject", df0, 1, false }, { "Eject DF1", "window.eject", df1, 1, false },
};

static const FileAction st_actions[] = {
    { "Mount DF0", "window.mount", mdf0, 2, false }, { "Mount DF0 and reset", "atarist.mount_reset", rdf0, 1, true },
    { "Mount DF1", "window.mount", mdf1, 2, false },
};
static const FileType filetypes[] = { { ".st", st_actions, 3 } };

static const MediaSlot media[] = {
    { "DF0", "atarist.df0.image", "window.eject", df0, 1, 0, ".st", "Mount DF0", 0, 0 },
    { "DF1", "atarist.df1.image", "window.eject", df1, 1, 0, ".st", "Mount DF1", 0, 0 },
};

// The bug report's state block (reads without side effects only)
static const ReportReg report_regs[] = {
    { "CTRL (b0 hold)", AS_CTRL, 1 }, { "MEM_CFG", AS_MEM_CFG, 1 }, { "MACH_CFG", AS_MACH_CFG, 1 }, { "MISC_CFG", AS_MISC_CFG, 1 },
    { "FLOPPY_CFG", AS_FLOPPY_CFG, 1 }, { "KEY_CFG", AS_KEY_CFG, 1 }, { "MOUSE_CFG", AS_MOUSE_CFG, 1 }, { "JOY_CFG", AS_JOY_CFG, 1 },
    { "STATUS (b2 paused, b3 IKBD loaded)", AS_STATUS, 1 }, { "FB_LATEST", AS_FB_LATEST, 1 }, { "FRAME_SEQ", AS_FRAME_SEQ, 1 },
    { "FB_OVERRUNS", AS_FB_OVERRUNS, 2 }, { "SHORT_LINES", AS_SHORT_LINES, 2 }, { "IKBD_SUM", AS_IKBD_SUM, 2 }, { "DLOG_STATUS", AS_DLOG_STATUS, 1 },
};

// ---- the contributor -------------------------------------------------------------------------------------------------------------------
static int op_as_poll(CoreCtx *c, const OpArgs &, OpOut &o)
{
    static uint32_t last;
    o.more = engines_poll(c);
    // S16: USB MIDI -> MIDI_TX (st_midi: 64-byte FIFO, 31250 baud). Only what the FIFO has room for; the rest waits in the driver's ring.
    if (c->started && !c->frozen && usb_midi_avail()) {
        int room = c->io->rd(AS_MIDI_TX) & 0x7F;
        uint8_t b[64];
        int n = usb_midi_get(b, room < 64 ? room : 64);
        for (int i = 0; i < n; i++) c->io->wr(AS_MIDI_TX, b[i]);
        if (n) o.more = 1;
    }
    uint32_t now = c->io->now_ms();
    // S14: the Viking card's picture (STATUS b7, set by the core once the driver uses the card) replaces the ST's on the layer
    static int vik_shown = 0;
    if (c->started && c->video) {
        int v = (c->io->rd(AS_STATUS) & AS_ST_VIKING) ? 1 : 0;
        if (v != vik_shown) {
            vik_shown = v;
            c->video->select_picture(v);
            if (!c->menu_open && !c->frozen) {
                c->video->show();
            }
        }
    }
    if (c->started && !c->frozen && now - last >= 10000) {
        last = now;
        uint32_t fc = (uint32_t)c->io->rd(AS_FRAMES) | ((uint32_t)c->io->rd(AS_FRAMES + 1) << 8);
        uint32_t ov = (uint32_t)c->io->rd(AS_FB_OVERRUNS) | ((uint32_t)c->io->rd(AS_FB_OVERRUNS + 1) << 8);
        printf("[atarist] status %02x frames %u overruns %u at %u ms\n", (unsigned)c->io->rd(AS_STATUS), (unsigned)fc, (unsigned)ov, (unsigned)now);
    }
    return OPE_OK;
}

// "Mount DF0 and reset": the disk goes into DF0 and the machine is reset, so the TOS boots from it.
static int op_mount_reset(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    if (win_mount(c, 0, a.s(0), o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static const ArgSpec mount_reset_arg[] = { ARG_PATH("path") };

static const MemMap st_mem = { 0, 0, false, "The ST's RAM is in the core's DDR2 window behind a cache; no window of the application reaches it" };

static void atarist_register(OpRegistry &r)
{
    r.contributor("atarist");
    MEM_OPS(r, st_mem, 0xFFFFFF);
    r.add_op("atarist.put_ikbd", rom_arg, 1, op_put_ikbd);
    r.add_op("atarist.poll", 0, 0, op_as_poll);
    r.add_op("atarist.mount_reset", mount_reset_arg, 1, op_mount_reset);
    r.add_state("atarist.df0.image", win_state<0>);
    r.add_state("atarist.df1.image", win_state<1>);
}

// ---- hold and release ------------------------------------------------------------------------------------------------------------------
// Hold: the disks are made consistent in their files, the machine is held (CTRL.HOLD; the core flushes its cache), the images are announced again.
static int as_init(CoreCtx *c, char *, int)
{
    usb_midi_enable(true);                       // S16: claim a USB MIDI keyboard from now on
    engines_before_hold(c);
    c->io->wr(AS_CTRL, AS_HOLD);
    c->io->mode_reset(true);
    engines_after_hold(c);
    return 0;
}

// The size of the TOS file now in the window, 0 when it is not known.
static uint32_t tos_loaded_size(CoreCtx *c)
{
    if (!c->eng) {
        return 0;
    }
    const RomSetState &rs = c->eng->rs;
    for (int i = 0; i < rs.count && i < ROMSET_MAX; i++) {
        if (rs.loaded[0] && !strcmp(rs.loaded, rs.m[i].name)) {
            return rs.m[i].c.size;
        }
    }
    return 0;
}

// Release: MISC_CFG b0 tells the core that the TOS is a 192 KB image (it is seen at $FC0000); the file went to AS_W_TOS in both cases. The write that
// releases the machine comes last: it starts the core's copy of the IKBD ROM.
static int as_release(CoreCtx *c, char *, int)
{
    c->io->wr(AS_MISC_CFG, (uint8_t)(regset_value(c, AS_MISC_CFG) | (tos_loaded_size(c) == AS_TOS192_BYTES ? AS_MISC_TOS192 : 0)));
    c->io->wr(AS_CTRL, 0);
    c->io->mode_reset(false);
    return 0;
}

static const char *const caps[] = { "floppy", "mouse", "midi" };
static const char ST_ID[4] = { 'A', 'T', 'S', 'T' };   // st_regs.v answers {"T","S","T","A"} (byte 3 first): tools/check_core_id.py compares

// ---- the record ------------------------------------------------------------------------------------------------------------------------
static const Setting settings[] = {
    { TOS_KEY, g_labels.item, ROMSET_MAX + 1, 0, WHEN_RESET, 0, 0, 0, 0, 0, 0, "TOS file" },
    { "RAM size (at next reset)", ram_names, 4, 0, WHEN_RESET, 0, &b_ram, 0, 0, 0, 0, "RAM size" },
    { "Machine (at next reset)", machine_names, 2, 0, WHEN_RESET, 0, &b_mach, 0, 0, 0, 0, "Machine" },
    { "Screen type (at next reset)", screen_names, 2, 0, WHEN_RESET, 0, &b_mono, 0, 0, 0, 0, "Screen type" },
    { "Blitter in ST mode (at next reset)", off_on, 2, 0, WHEN_RESET, 0, &b_blit, 0, 0, 0, 0, "Blitter in ST mode" },
    { "Border (at next reset)", border_names, 3, 0, WHEN_RESET, 0, &b_border, 0, 0, 0, 0, "Border" },
    { "Viking card (at next reset)", off_on, 2, 0, WHEN_RESET, 0, &b_vik, 0, 0, 0, 0, "Viking card" },   // S14: 1280 x 1024 mono, driver mist_vhi.prg
    { "Floppy write protect", no_yes, 2, 0, WHEN_LIVE, 0, &b_fwp, 0, 0, 0, 0, "Floppy write protect" },   // S12: live (st_core reads FLOPPY_CFG b1:0 through two flops; TOS sees the change as a disk change)
    { "Keyboard layout", layout_names, 2, 0, WHEN_LIVE, 0, &b_key, 0, "input" },
    { "Joystick ports", joy_names, 2, 0, WHEN_LIVE, 0, &b_joy, 0, "input" },
    { "Joystick port 0", port0_names, 2, 0, WHEN_LIVE, 0, &b_port0, 0, "input" },
    { "Mouse Y direction", dir_names, 2, 0, WHEN_LIVE, 0, &b_my, 0, "input" },
    { "Mouse X direction", dir_names, 2, 0, WHEN_LIVE, 0, &b_mx, 0, "input" },
    { "Mouse buttons", btn_names, 2, 0, WHEN_LIVE, 0, &b_mbtn, 0, "input" },
    { "LED Load Indicator", led_names, 2, 0, WHEN_LIVE, "led.load", 0 },
    // the USB driver's sensitivity 1 .. 16 (8 = 1:1) and acceleration, as the Amiga: applied by the base operations mouse.sens / mouse.accel
    { "Mouse Sensitivity", mouse_sens_names, 16, 7, WHEN_LIVE, "mouse.sens", 0, 1, "input", 0, 0, "Mouse sensitivity" },
    { "Mouse Acceleration", mouse_acc_names, 2, 0, WHEN_LIVE, "mouse.accel", 0, 0, "input", 0, 0, "Mouse acceleration" },
};

static CoreDesc make()
{
    CoreDesc d;
    memset(&d, 0, sizeof(d));
    memcpy(d.id, ST_ID, 4);
    d.cor_name = "Atari ST/STe (MegaST, 68000)";  // cores/atarist/mono/core.toml `name`
    d.title = "Atari ST";
    d.short_title = "ST";
    d.folder = "atarist";                        // roms/atarist: TOS images and the IKBD ROM
    d.store = "Atari ST Settings";
    d.min_contract = 1;
    d.roms = roms; d.nroms = 1;
    d.settings = settings; d.nsettings = (int)(sizeof(settings) / sizeof(settings[0]));
    d.tasks = tasks; d.ntasks = (int)(sizeof(tasks) / sizeof(tasks[0]));
    d.filetypes = filetypes; d.nfiletypes = 1;
    d.media = media; d.nmedia = 2;
    d.machine_info = "Machine,RAM size,Screen type";
    // 640 x 400 RGB565 at scale 2 on 1920 x 1080 (x0 320, y0 140); four buffers 0x80000 apart, the registers say where (PLAN.md S6)
    d.video = { 640, 400, 2, 320, 140, 0x01000000u + AS_W_FB, AS_FB_STRIDE_BYTES, 4, AS_FB_LATEST, AS_FRAME_SEQ, AS_FB_BASE, AS_FB_STRIDE, 2 };
    // S14: the Viking card's picture, 1280 x 1024 RGB565 at scale 1 (x0 320, y0 28), one buffer that st_vfb keeps current (no flips, no registers).
    // h60 = 1024 (the same in both families): Video::alt_height() sets the visible window (vw_ / vh_) only for an alternative with h60; with 0
    // the window stayed the ST's 640 x 400 (board, build ebc5130a: the top-left 640 x 400 of the card's picture, at the ST picture's place).
    static const VideoDesc vik_video = { 1280, 1024, 1, 320, 28, 0x01000000u + AS_W_VFB, 0, 1, AS_FB_LATEST, AS_FRAME_SEQ, 0, 0, 2, 0, 1024 };
    d.alt_video = &vik_video;
    d.freeze = { AS_STATUS, AS_ST_PAUSED, 200, false };
    d.init = as_init;
    d.release = as_release;
    d.reset_ms = 20;
    d.service_op = "atarist.poll";               // media.poll plus one console line every 10 s
    d.service_period_ms = 5;
    d.register_ops = atarist_register;
    d.caps = caps; d.ncaps = 2;
    d.core_id = "atarist";
    d.report_regs = report_regs; d.nreport_regs = (int)(sizeof(report_regs) / sizeof(report_regs[0]));
    d.romset = &tos_set;
    d.window_media = &floppies;
    d.mouse = &mouse;
    d.hotkeys = &hk_amiga;                      // S12: the menu hotkey (C= + RUN/STOP + RESTORE; F7 > Hotkeys), as the Amiga cores: CTRL and C= are ST keys (hk_defaults.h)
    return d;
}

extern const CoreDesc atarist_desc;
const CoreDesc atarist_desc = make();
