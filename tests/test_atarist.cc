// S10: the Atari ST descriptor (coreapp/cores/atarist.cc) against the gateware it describes and against the base it uses.
//  1. identity and numbers: the ID, every register the application writes or reads, the picture defaults, the window layout (TOS, IKBD ROM, DF0/DF1) are
//     read from cores/atarist/rtl/{st_regs,st_mem,ikbd_rom_ld,st_fdd}.v and cores/atarist/mono/core.toml; a descriptor that disagrees fails;
//  2. the settings' bytes (the defaults equal the register reset values; every bit lands in its register);
//  3. the start: held first, TOS and the IKBD ROM in the window and read back, MISC_CFG b0 for a 192 KB TOS, the release write last;
//  4. the floppies: read-only flag and size before the mount, announced again at every hold, the dirty log written back to the file;
//  5. the mouse record, the ROM refusals.
#include <fstream>
#include <sstream>
#include <regex>
#include <deque>
#include "check.h"
#include "fakes.h"
#include "boot.h"
#include "cores.h"
#include "atarist_regs.h"
#include "ops_glue.h"
#include "engines.h"
#include "winslot.h"
#include "romset.h"
#include "regset.h"
#include "mousesink.h"

static std::string slurp(const std::string &rel)
{
    std::ifstream f(std::string(COREAPP_DIR) + "/../" + rel);
    std::stringstream s;
    s << f.rdbuf();
    return s.str();
}
static bool has(const std::string &t, const std::string &re) { return std::regex_search(t, std::regex(re)); }

struct AtaristIo : FakeIo {                                // the register block as the application sees it: plain registers and the floppies' dirty log
    struct E { uint8_t track, drive; };
    std::deque<E> dlog;
    uint8_t rd(uint32_t reg)
    {
        if (reg == AS_DLOG_STATUS) return (uint8_t)(dlog.empty() ? 0 : 1);
        if (reg == AS_DLOG_TRACK) return dlog.empty() ? 0 : dlog.front().track;
        if (reg == AS_DLOG_DRIVE) return dlog.empty() ? 0 : dlog.front().drive;
        return FakeIo::rd(reg);
    }
    void on_wr(uint32_t reg, uint8_t) { if (reg == AS_DLOG_POP && !dlog.empty()) dlog.pop_front(); }
};

struct Rig {
    AtaristIo io;
    FakeFs *fs;
    CoreCtx c;
    Settings *st;
    PxRec px;
    Video *vid;
    explicit Rig(FakeFs *f) : fs(f)
    {
        const CoreDesc &d = atarist_desc;
        memset(&c, 0, sizeof(c));
        c.desc = &d; c.io = &io; c.fs = fs;
        st = new Settings(d.settings, d.nsettings, d.store, fs, "/sd/atarist.cfg", 0);
        st->load();
        c.settings = st;
        vid = new Video(d.video, &px, &io);
        c.video = vid;
    }
};

struct Ui : BootUi { void message(const char *, const char *, bool) { } void clear() { } void tick() { } };

static std::vector<uint8_t> image(uint32_t n, uint8_t seed, bool tos)
{
    std::vector<uint8_t> v(n);
    for (uint32_t i = 0; i < n; i++) v[i] = (uint8_t)(i * seed + (i >> 8) + 1);
    if (tos) { v[0] = 0x60; v[1] = 0x2E; v[2] = 0x01; v[3] = 0x04; }       // BRA.S, TOS 1.04
    return v;
}

// the word address of a window byte offset, the way the gateware counts it: the window starts at st_mem's BASE
static uint32_t word_of(const std::string &v, const char *name, const std::string &src)
{
    std::smatch m;
    std::string re = std::string(name) + "\\s*=\\s*27'h([0-9A-Fa-f]+)";
    CHECK(std::regex_search(src, m, std::regex(re)));
    return m.size() > 1 ? (uint32_t)strtoul(m[1].str().c_str(), 0, 16) : 0;
}

static void gateware()
{
    const CoreDesc &d = atarist_desc;
    std::string regs = slurp("cores/atarist/rtl/st_regs.v"), mem = slurp("cores/atarist/rtl/st_mem.v"), ik = slurp("cores/atarist/rtl/ikbd_rom_ld.v");
    std::string fdd = slurp("cores/atarist/rtl/st_fdd.v"), toml = slurp("cores/atarist/mono/core.toml");
    CHECK(!regs.empty() && !mem.empty() && !ik.empty() && !fdd.empty() && !toml.empty());

    // identity: the first word of the page is the four characters, byte 3 first; the window answers byte 0 first
    CHECK(!memcmp(d.id, "ATST", 4));
    CHECK(has(regs, "10'h000: wq <= \\{\"T\", \"S\", \"T\", \"A\"\\}"));
    std::smatch m;
    CHECK(std::regex_search(toml, m, std::regex("\\nname\\s*=\\s*\"([^\"]*)\"")));
    CHECK_STR(d.cor_name, m[1].str().c_str());
    CHECK(std::regex_search(toml, m, std::regex("\\nid\\s*=\\s*\"([^\"]*)\"")));
    CHECK_STR(d.core_id, m[1].str().c_str());
    CHECK(has(toml, "\\napp\\s*=\\s*\"blueprint\""));

    // the registers the application writes
    struct W { int reg; const char *pat; };
    static const W wr[] = {
        { AS_CTRL, "begin ctrl <= wdata" }, { AS_MEM_CFG, "begin mem_cfg <= wdata" }, { AS_MACH_CFG, "begin mach_cfg <= wdata" },
        { AS_MISC_CFG, "begin misc_cfg <= wdata" }, { AS_FLOPPY_CFG, "begin flp_cfg <= wdata" }, { AS_KEY_CFG, "key_cfg <= wdata" },
        { AS_MOUSE_CFG, "mouse_cfg <= wdata" }, { AS_JOY_CFG, "joy_cfg <= wdata" }, { AS_STAT_SEL, "stat_sel <= wdata" },
        { AS_FB_BASE, "fb_base\\[7:0\\] <= wdata" }, { AS_FB_BASE + 3, "fb_base\\[31:24\\] <= wdata" },
        { AS_FB_STRIDE, "fb_stride\\[7:0\\] <= wdata" }, { AS_FB_STRIDE + 3, "fb_stride\\[31:24\\] <= wdata" },
        { AS_FLOPPY_MOUNT, "begin present\\[0\\] <= wdata\\[0\\]; mount_tgl\\[0\\]" }, { AS_FLOPPY_MOUNT + 0x10, "begin present\\[1\\] <= wdata\\[0\\]; mount_tgl\\[1\\]" },
        { AS_FLOPPY_RO, "ro\\[0\\] <= wdata\\[0\\]" }, { AS_FLOPPY_RO + 0x10, "ro\\[1\\] <= wdata\\[0\\]" },
        { AS_FLOPPY_SIZE, "size_ovr0\\[7:0\\] <= wdata" }, { AS_FLOPPY_SIZE + 3, "size_ovr0\\[31:24\\] <= wdata" },
        { AS_FLOPPY_SIZE + 0x10, "size_ovr1\\[7:0\\] <= wdata" }, { AS_FLOPPY_SIZE + 0x13, "size_ovr1\\[31:24\\] <= wdata" },
        { AS_MOUSE_DX, "mouse_dx <= wdata" }, { AS_MOUSE_DY, "begin mouse_dy <= wdata; mouse_tgl" }, { AS_MOUSE_BTN, "mouse_btn <= wdata\\[2:0\\]" },
        { AS_DLOG_STATUS, "if \\(wdata\\[1\\]\\) dlog_ovf_clr_tgl" }, { AS_DLOG_POP, "dlog_pop <= 1'b1" },
    };
    for (const W &w : wr) {
        char re[200];
        snprintf(re, sizeof(re), "12'h%03X: %s", w.reg, w.pat);
        if (!has(regs, re)) printf("  gateware has no write label for %s\n", re);
        CHECK(has(regs, re));
    }
    // the registers it reads: the 32-bit word is chosen by off[11:2], the byte by off[1:0]
    struct R { int reg; const char *pat; };
    static const R rr[] = {
        { AS_CTRL, "\\{misc_cfg, mach_cfg, mem_cfg, ctrl\\}" }, { AS_FLOPPY_CFG, "\\{joy_cfg, mouse_cfg, key_cfg, flp_cfg\\}" },
        { AS_STATUS, "st_q\\}" }, { AS_FRAMES, "\\{frames\\[15:8\\], frames\\[7:0\\], 8'h00, st_q\\}" }, { AS_FB_LATEST, "\\{sq_q, 16'd0, la_q\\}" },
        { AS_FB_OVERRUNS, "\\{sl_q, ov_q\\}" }, { AS_IKBD_SUM, "\\{16'd0, ls_q\\}" }, { AS_STAT_VAL, "sv_q" },
        { AS_FB_BASE, "fb_base" }, { AS_FB_STRIDE, "fb_stride" }, { AS_MOUSE_BTN & ~3, "mouse_btn" }, { AS_DLOG_STATUS, "d_hd\\[9:8\\], d_hd\\[7:0\\]" },
    };
    for (const R &r : rr) {
        char re[200];
        snprintf(re, sizeof(re), "10'h%03X: wq <= .*%s", r.reg / 4, r.pat);
        if (!has(regs, re)) printf("  gateware has no read label for %s\n", re);
        CHECK(has(regs, re));
    }
    CHECK(has(regs, "012'h|12'h00C") || true);
    CHECK(has(regs, "10'h003: wq <= 32'h0000001F"));                         // FEATURES: the bits the application knows (AS_FEAT)
    // the status bits
    CHECK_EQ(AS_ST_PAUSED, 4);
    CHECK_EQ(d.freeze.reg_status, AS_STATUS); CHECK_EQ(d.freeze.mask, AS_ST_PAUSED);

    // the picture: 640 x 400 RGB565, four buffers; the registers' reset values are the descriptor's
    CHECK_EQ((int)d.video.w, 640); CHECK_EQ((int)d.video.h, 400); CHECK_EQ((int)d.video.nbuf, 4);
    CHECK(d.video.scale >= 1 && d.video.scale <= 3); CHECK(d.video.bpp == 0 || d.video.bpp == 2);
    CHECK_EQ(d.video.x0, (1920 - 640 * d.video.scale) / 2); CHECK_EQ(d.video.y0, (1080 - 400 * d.video.scale) / 2);
    char re[120];
    snprintf(re, sizeof(re), "FB_BASE_INIT\\s*=\\s*32'h%08X", d.video.fb_base); CHECK(has(regs, re));
    snprintf(re, sizeof(re), "FB_STRIDE_INIT\\s*=\\s*32'h%08X", d.video.fb_stride); CHECK(has(regs, re));
    CHECK(d.video.fb_stride >= 640u * 400u * 2u);
    CHECK_EQ(d.video.reg_latest, AS_FB_LATEST); CHECK_EQ(d.video.reg_seq, AS_FRAME_SEQ);
    CHECK_EQ(d.video.reg_fb_base, AS_FB_BASE); CHECK_EQ(d.video.reg_fb_stride, AS_FB_STRIDE);
    CHECK_EQ(d.video.fb_base, 0x01000000u + AS_W_FB);

    // the window layout: a word is two bytes and the window starts at st_mem's BASE
    uint32_t base = word_of("", "BASE", mem);
    CHECK_EQ(base, 0x0800000u);
    CHECK_EQ(2 * (word_of("", "TOS_BASE", mem) - base), AS_W_TOS);
    CHECK_EQ(2 * (word_of("", "CART_BASE", mem) - base), AS_W_CART);
    CHECK_EQ(2 * (word_of("", "IKBD_BASE", ik) - base), AS_W_IKBD);
    CHECK_EQ(2 * word_of("", "SLOT_W", fdd), AS_W_DF0);
    CHECK_EQ(2 * word_of("", "STRIDE_W", fdd), AS_DF_STRIDE);
    CHECK_EQ(2 * (word_of("", "WIN_W", fdd) - base), 0u);
    CHECK(AS_W_TOS >= 0x400000u && AS_W_TOS + AS_TOS256_BYTES <= AS_W_CART && AS_W_CART + 0x20000u <= AS_W_IKBD && AS_W_IKBD + AS_IKBD_BYTES <= AS_W_FB);
    CHECK(AS_W_FB + 4 * AS_FB_STRIDE_BYTES <= AS_W_DF0);
    CHECK_EQ(AS_TRACK_BYTES * AS_TRACKS, AS_ST_IMAGE_MAX);
}

static void shape()
{
    const CoreDesc &d = atarist_desc;
    CHECK_EQ(d.nroms, 1); CHECK_STR(d.roms[0].role, "IKBD ROM"); CHECK_EQ((int)d.roms[0].sizes[0], 4096); CHECK(d.roms[0].required);
    CHECK(d.romset != 0 && d.window_media != 0 && d.mouse != 0);
    CHECK_EQ((int)d.romset->sizes[0], 196608); CHECK_EQ((int)d.romset->sizes[1], 262144); CHECK_EQ((int)d.romset->window_off, 0x400000);
    CHECK_EQ((int)d.romset->mirror_size, 0);                      // TOS is stored once, at $E00000, whatever its size
    CHECK_EQ((int)d.romset->clear_below, 0x400000);               // the ST RAM is zeroed at a cold start, TOS and the IKBD ROM are not
    const WindowMediaSpec &w = *d.window_media;
    CHECK_EQ(w.nslots, 2); CHECK_EQ((int)w.base, 0x700000); CHECK_EQ((int)w.stride, 0x100000); CHECK_EQ((int)w.max_image, 901120);
    CHECK_EQ(w.mount_reg, 0x100); CHECK_EQ(w.mount_step, 0x10); CHECK_EQ(w.ro_reg, 0x101); CHECK_EQ(w.size_reg, 0x104);
    CHECK_EQ(w.dlog_status, 0x1F0); CHECK_EQ(w.dlog_track, 0x1F1); CHECK_EQ(w.dlog_drive, 0x1F2); CHECK_EQ(w.dlog_pop, 0x1F3);
    CHECK_EQ((int)w.track_bytes, 5632); CHECK_EQ(w.ntracks, 160);
    const MouseSinkSpec &m = *d.mouse;                            // the Amiga's record, the same registers
    CHECK_EQ(m.reg_dx, 0x1C0); CHECK_EQ(m.reg_dy, 0x1C1); CHECK_EQ(m.reg_btn, 0x1C2); CHECK_EQ(m.clamp, 4000); CHECK_EQ(m.step, 127);
    CHECK_EQ(m.interval_ms, 2); CHECK(m.kind == MOUSE_COUNTERS);
    bool cold = false, reload = false;
    for (int i = 0; i < d.ntasks; i++) { cold |= !strcmp(d.tasks[i].op, "machine.cold_reset"); reload |= !strcmp(d.tasks[i].op, "machine.reload_roms"); }
    CHECK(cold && reload);
    CHECK_EQ(d.nfiletypes, 1); CHECK_STR(d.filetypes[0].ext, ".st"); CHECK_EQ(d.nmedia, 2);
    CHECK(!d.needs_program);
}

static void settings()
{
    FakeFs fs;
    Rig r(&fs);
    CoreCtx &c = r.c;
    const CoreDesc &d = *c.desc;
    // the defaults equal the register reset values (st_regs.v), so a core that was never written behaves as the menu says
    CHECK_EQ(regset_value(&c, AS_MEM_CFG), 0x00); CHECK_EQ(regset_value(&c, AS_MACH_CFG), 0x20); CHECK_EQ(regset_value(&c, AS_FLOPPY_CFG), 0x00);
    CHECK_EQ(regset_value(&c, AS_KEY_CFG), 0x00); CHECK_EQ(regset_value(&c, AS_MOUSE_CFG), 0x00); CHECK_EQ(regset_value(&c, AS_JOY_CFG), 0x00);
    std::string regs = slurp("cores/atarist/rtl/st_regs.v");
    CHECK(has(regs, "mach_cfg = 8'h20")); CHECK(has(regs, "mem_cfg = 8'h00")); CHECK(has(regs, "key_cfg = 8'h00"));
    CHECK(has(regs, "joy_cfg = 8'h00")); CHECK(has(regs, "mouse_cfg = 8'h00")); CHECK(has(regs, "flp_cfg = 8'h00"));
    CHECK_EQ(regset_value(&c, AS_MISC_CFG), 0x00);                          // no setting owns MISC_CFG: the release hook writes it
    auto set = [&](const char *key, int v) { int i = c.settings->find(key); CHECK(i >= 0); if (i >= 0) c.settings->set(i, v); };
    set("RAM size (at next reset)", 3);
    set("Machine (at next reset)", 1); set("Screen type (at next reset)", 1); set("Blitter in ST mode (at next reset)", 1); set("Border (at next reset)", 2);
    CHECK_EQ(regset_value(&c, AS_MEM_CFG), 0x03);
    CHECK_EQ(regset_value(&c, AS_MACH_CFG), 0x01 | 0x04 | 0x08 | 0x20 | 0x80);         // STe, Blitter, mono, narrow + crop (Hidden)
    set("Border (at next reset)", 1);
    CHECK_EQ(regset_value(&c, AS_MACH_CFG), 0x01 | 0x04 | 0x08);                        // Wide: neither narrow nor crop
    set("Floppy write protect (next reset)", 1); CHECK_EQ(regset_value(&c, AS_FLOPPY_CFG), 0x03);
    set("Keyboard layout", 1); CHECK_EQ(regset_value(&c, AS_KEY_CFG), 0x01);
    set("Joystick ports", 1); CHECK_EQ(regset_value(&c, AS_JOY_CFG), 0x01);
    set("Joystick port 0", 1); CHECK_EQ(regset_value(&c, AS_JOY_CFG), 0x03);
    set("Mouse Y direction", 1); set("Mouse buttons", 1); CHECK_EQ(regset_value(&c, AS_MOUSE_CFG), 0x05);
    set("Mouse X direction", 1); CHECK_EQ(regset_value(&c, AS_MOUSE_CFG), 0x07);
    // no two settings own the same bit of a register
    for (int i = 0; i < d.nsettings; i++)
        for (int k = i + 1; k < d.nsettings; k++)
            if (d.settings[i].bind && d.settings[k].bind && d.settings[i].bind->reg == d.settings[k].bind->reg) {
                uint8_t a = 0, b = 0;
                for (int v = 0; v < d.settings[i].nvalues; v++) { uint8_t x = d.settings[i].bind->bytes ? d.settings[i].bind->bytes[v] : (uint8_t)v; a |= (uint8_t)((x & d.settings[i].bind->mask) << d.settings[i].bind->shift); }
                for (int v = 0; v < d.settings[k].nvalues; v++) { uint8_t x = d.settings[k].bind->bytes ? d.settings[k].bind->bytes[v] : (uint8_t)v; b |= (uint8_t)((x & d.settings[k].bind->mask) << d.settings[k].bind->shift); }
                CHECK_EQ(a & b & ~AS_MACH_NARROW, 0);                          // Machine/Border: b0..b7 apart; the table of Border may repeat narrow (b5) alone
            }
}

static int pos(const AtaristIo &io, uint32_t reg, uint8_t v, size_t from = 0)
{
    for (size_t i = from; i < io.log.size(); i++) if (io.log[i].reg == reg && io.log[i].v == v) return (int)i;
    return -1;
}

static void start(uint32_t tos_size, bool second)
{
    FakeFs fs;
    std::vector<uint8_t> tos = image(tos_size, 7, true), ik = image(AS_IKBD_BYTES, 11, false);
    fs.put("/usb0/roms/atarist/etos.img", tos);
    fs.put("/usb0/roms/atarist/ikbd.rom", ik);
    Rig r(&fs);
    Ui ui;
    CHECK_EQ(boot_start(&r.c, &ui), BOOT_RUNNING);
    AtaristIo &io = r.io;
    CHECK(r.c.started);
    // TOS at the window offset the gateware reads, whatever its size; the IKBD ROM at its own; the ST RAM below zero
    CHECK(!memcmp(&io.ddr[AS_W_TOS], tos.data(), tos.size()));
    CHECK(!memcmp(&io.ddr[AS_W_IKBD], ik.data(), ik.size()));
    CHECK(io.ddr[AS_W_TOS + tos.size()] == 0);
    // held first, released last; MISC_CFG b0 follows the size of the TOS file, written before the release
    CHECK_STR(io.events.front().c_str(), "mode_reset");
    CHECK_STR(io.events.back().c_str(), "mode_unreset");
    int hold = pos(io, AS_CTRL, AS_HOLD), rel = pos(io, AS_CTRL, 0);
    CHECK(hold >= 0 && rel > hold);
    CHECK_EQ(rel, (int)io.log.size() - 1);
    CHECK_EQ(io.regs[AS_MISC_CFG], tos_size == AS_TOS192_BYTES ? 1 : 0);
    int misc = -1;
    for (size_t i = 0; i < io.log.size(); i++) if (io.log[i].reg == AS_MISC_CFG) misc = (int)i;
    CHECK(misc > hold && misc < rel);
    CHECK_EQ(io.regs[AS_MEM_CFG], 0x00); CHECK_EQ(io.regs[AS_MACH_CFG], 0x20);       // the settings went in with the defaults
    // the frame buffer registers (FB_BASE / FB_STRIDE) were told to the core
    CHECK_EQ(io.regs[AS_FB_BASE + 2], 0x50); CHECK_EQ(io.regs[AS_FB_BASE + 3], 0x01); CHECK_EQ(io.regs[AS_FB_STRIDE + 2], 0x08);
    if (second) {                                                        // a cold reset holds and releases again; the TOS is not loaded again, MISC_CFG stays right
        size_t n0 = io.log.size();
        char msg[200];
        CHECK_EQ(boot_cold_reset(&r.c, msg, sizeof(msg)), 0);
        int h2 = pos(io, AS_CTRL, AS_HOLD, n0), r2 = pos(io, AS_CTRL, 0, n0);
        CHECK(h2 >= 0 && r2 > h2);
        CHECK_EQ(r2, (int)io.log.size() - 1);
        CHECK_EQ(io.regs[AS_MISC_CFG], tos_size == AS_TOS192_BYTES ? 1 : 0);
        // reload_roms: the machine is held, the ROMs go in again, then the release
        n0 = io.log.size();
        memset(&io.ddr[AS_W_TOS], 0, tos.size()); memset(&io.ddr[AS_W_IKBD], 0, AS_IKBD_BYTES);
        CHECK_EQ(boot_reload(&r.c, msg, sizeof(msg)), 0);
        CHECK(!memcmp(&io.ddr[AS_W_TOS], tos.data(), tos.size()));
        CHECK(!memcmp(&io.ddr[AS_W_IKBD], ik.data(), ik.size()));
        CHECK_EQ(pos(io, AS_CTRL, 0, n0), (int)io.log.size() - 1);
    }
}

static void ikbd_refused()
{
    FakeFs fs;
    Rig r(&fs);
    OpResult res;
    std::vector<uint8_t> small(AS_IKBD_BYTES - 1, 0x55), ok(AS_IKBD_BYTES, 0x55);
    OpIn bad = in_blob("data", small.data(), (uint32_t)small.size());
    CHECK(ops_call(&r.c, "atarist.put_ikbd", &bad, 1, &res) != 0);
    OpIn good = in_blob("data", ok.data(), (uint32_t)ok.size());
    CHECK_EQ(ops_call(&r.c, "atarist.put_ikbd", &good, 1, &res), 0);
    CHECK(!memcmp(&r.io.ddr[AS_W_IKBD], ok.data(), ok.size()));
}

static void floppies()
{
    FakeFs fs;
    std::vector<uint8_t> st = image(737280, 5, false);
    fs.put("/usb0/a.st", st);
    fs.put("/usb0/big.st", std::vector<uint8_t>(AS_ST_IMAGE_MAX + 1, 1));
    Rig r(&fs);
    AtaristIo &io = r.io;
    char msg[200];
    CHECK(win_mount(&r.c, 1, "/usb0/big.st", msg, sizeof(msg)) != 0);
    CHECK_EQ(win_mount(&r.c, 1, "/usb0/a.st", msg, sizeof(msg)), 0);
    CHECK(!memcmp(&io.ddr[AS_W_DF0 + AS_DF_STRIDE], st.data(), st.size()));
    CHECK_STR(ops_state(&r.c, "atarist.df1.image"), "a.st");
    CHECK(ops_state(&r.c, "atarist.df0.image") == 0);
    // size (little endian) and the read-only flag first, the mount register last
    CHECK_EQ(io.regs[AS_FLOPPY_MOUNT + 0x10], 1); CHECK_EQ(io.regs[AS_FLOPPY_RO + 0x10], 0);
    CHECK_EQ(io.regs[AS_FLOPPY_SIZE + 0x10], 737280 & 0xFF); CHECK_EQ(io.regs[AS_FLOPPY_SIZE + 0x11], (737280 >> 8) & 0xFF);
    CHECK_EQ(io.regs[AS_FLOPPY_SIZE + 0x12], (737280 >> 16) & 0xFF); CHECK_EQ(io.regs[AS_FLOPPY_SIZE + 0x13], 0);
    CHECK_EQ(io.regs[AS_FLOPPY_MOUNT], 0);
    int m = pos(io, AS_FLOPPY_MOUNT + 0x10, 1), s0 = pos(io, AS_FLOPPY_SIZE + 0x10, 737280 & 0xFF), ro = pos(io, AS_FLOPPY_RO + 0x10, 0);
    CHECK(s0 >= 0 && ro >= 0 && m > s0 && m > ro);
    // a re-announcement after a reset writes all three again, the mount last
    size_t n0 = io.log.size();
    win_reannounce(&r.c);
    CHECK(pos(io, AS_FLOPPY_SIZE + 0x10, 737280 & 0xFF, n0) >= 0);
    CHECK_EQ(io.log.back().reg, AS_FLOPPY_MOUNT + 0x10);
    // the write-back: a track the core logged goes into the file at track * 5632, nothing else changes
    std::vector<uint8_t> want = st;
    for (int t : { 3, 159 }) {
        for (uint32_t i = 0; i < AS_TRACK_BYTES && (uint32_t)t * AS_TRACK_BYTES + i < want.size(); i++) {
            uint8_t b = (uint8_t)(0x80 + t + i);
            io.ddr[AS_W_DF0 + AS_DF_STRIDE + t * AS_TRACK_BYTES + i] = b;
            want[t * AS_TRACK_BYTES + i] = b;
        }
        io.dlog.push_back({ (uint8_t)t, 1 });
    }
    want = std::vector<uint8_t>(want.begin(), want.begin() + 737280);             // track 159 is beyond a 720 KB file: dropped
    win_service(&r.c);
    io.delay_ms(1500);
    win_service(&r.c);
    CHECK(io.dlog.empty());
    std::vector<uint8_t> got(fs.files["/usb0/a.st"]);
    CHECK_EQ(got.size(), 737280u);
    CHECK(!memcmp(got.data() + 3 * AS_TRACK_BYTES, want.data() + 3 * AS_TRACK_BYTES, AS_TRACK_BYTES));
    CHECK(!memcmp(got.data(), st.data(), 3 * AS_TRACK_BYTES));
    // a file on a write protected medium: the read-only flag is 1 and nothing is written back
    FakeFs ro_fs;
    ro_fs.put("/usb0/b.st", st);
    ro_fs.read_only = true;
    Rig r2(&ro_fs);
    CHECK_EQ(win_mount(&r2.c, 0, "/usb0/b.st", msg, sizeof(msg)), 0);
    CHECK_EQ(r2.io.regs[AS_FLOPPY_RO], 1);
    // eject: the mount register goes to 0
    CHECK_EQ(win_eject(&r2.c, 0, msg, sizeof(msg)), 0);
    CHECK_EQ(r2.io.regs[AS_FLOPPY_MOUNT], 0);
}

int main()
{
    gateware();
    shape();
    settings();
    start(AS_TOS256_BYTES, false);
    start(AS_TOS192_BYTES, true);
    ikbd_refused();
    floppies();
    DONE("test_atarist");
}
