// S20: the core's poll (atarist.cc op_as_poll), the base's real video.cc and a model of the pixel layer, OLD gateware (a flip asked for by PX_BACK is carried out
// at the next frame start, a write of PX_FRONT does not drop it). The frame start comes at a random point of every sequence of register writes. Checked: whatever
// the order of ST flips, card on / off, menu open / close and resets, the layer shows the Viking's buffer with the Viking's size within 250 ms and never leaves
// it while the card is in use; back to the ST, the ST's buffers come back; a release with the card on clears the card's RAM and its picture alike.
// And MIDI OUT: every byte of the FIFO goes to the USB side, in order.
#include "check.h"
#include "cores.h"
#include "fakes.h"
#include "atarist_regs.h"
#include "engines.h"
#include "ops_glue.h"
#include "ctx.h"
#include "videomode.h"
#include <deque>
#include <stdlib.h>
extern const CoreDesc atarist_desc;
const CoreDesc *const core_table[] = { &atarist_desc, 0 };
extern std::vector<uint8_t> midi_sent;

struct Layer {
    uint32_t reg[0x100 / 4], front = 0, back = 0; bool pend = false; int phase = 0;
    Layer() { memset(reg, 0, sizeof(reg)); }
    void maybe_vsync() { if (rand() % 9 == 0) vsync(); }
    void vsync() { if (pend) { front = back; pend = false; } }
    void w32(uint32_t r, uint32_t v)
    {
        maybe_vsync();
        if (r >= 0x6000 && r < 0x6100) reg[(r - 0x6000) / 4] = v;
        if (r == PX_FRONT) front = v;
        if (r == PX_BACK) { back = v; pend = true; }
        maybe_vsync();
    }
    uint32_t size() const { return reg[(PX_SIZE - 0x6000) / 4]; }
    bool on() const { return reg[(PX_CTRL - 0x6000) / 4] & 1; }
};
struct Px : PxPort { Layer *l; void w32(uint32_t r, uint32_t v) { l->w32(r, v); } };
struct StIo : FakeIo {
    Layer *l; uint8_t stg[4]; bool deaf = false; std::deque<uint8_t> midi; int zero_ctrl = 0; std::vector<uint8_t> vik_at_release;
    void wr(uint32_t r, uint8_t v)
    {
        if (r >= 0x6000 && r < 0x7000) { stg[r & 3] = v; if ((r & 3) == 3 && !deaf) l->w32(r & ~3u, stg[0] | stg[1] << 8 | stg[2] << 16 | (uint32_t)v << 24); return; }
        if (r == AS_MIDI_RX_POP) { if (!midi.empty()) midi.pop_front(); return; }
        FakeIo::wr(r, v);
    }
    uint8_t rd(uint32_t r)
    {
        if (r == AS_MIDI_RX_ST) return midi.empty() ? 0 : 1;
        if (r == AS_MIDI_RX) return midi.empty() ? 0xEE : midi.front();
        if (r == AS_MIDI_TX) return 64;
        return FakeIo::rd(r);
    }
};

static void poll(CoreCtx *c) { OpResult r; ops_call_direct(c, "atarist.poll", 0, 0, &r); }

static int run(bool deaf, int *wrong_ms)
{
    int wrong = 0;
    *wrong_ms = 0;
    for (int seed = 1; seed <= 400; seed++) {
        srand(seed);
        Layer lay; Px px; px.l = &lay; StIo io; io.l = &lay; io.deaf = deaf; FakeFs fs; CoreCtx c;
        memset(&c, 0, sizeof(c));
        c.desc = &atarist_desc; c.io = &io; c.fs = &fs;
        Settings st(atarist_desc.settings, atarist_desc.nsettings, atarist_desc.store, &fs, "", 0);
        st.load(); c.settings = &st;
        Video v(atarist_desc.video, &px, &io);
        v.set_alt(atarist_desc.alt_video);
        c.video = &v;
        engines_of(&c);
        v.init(); v.set_mode(VID_HDMI_1080P, VID_SYS_NTSC60); v.show();
        c.started = true;
        bool vik = false; uint8_t seq = 0; int since = 0;
        io.t = 1000; io.us = 1000000;
        for (int ms = 0; ms < 4000; ms += 5) {
            io.advance(5000);
            if (rand() % 3 == 0) { seq++; io.regs[AS_FRAME_SEQ] = seq; io.regs[AS_FB_LATEST] = 0x80 | (seq & 3); }       // the ST writes 71 frames a second
            if (rand() % 120 == 0) { vik = !vik; io.regs[AS_STATUS] = vik ? AS_ST_VIKING : 0; since = 0; }
            if (rand() % 150 == 0) {                                                                                      // the menu: its own buffers, its own flips
                c.menu_open = true; v.hide();
                for (int k = 0; k < 4; k++) { lay.w32(PX_FRONT, 0x05000000 + k * 0x100000); lay.w32(PX_BACK, 0x05800000 + k * 0x100000); poll(&c); io.advance(5000); }
                CHECK(lay.front >= 0x05000000);                                                                           // the core's poll left the menu's layer alone
                c.menu_open = false; v.show(); since = 0;
            }
            if (rand() % 300 == 0) { char m[80]; atarist_desc.init(&c, m, sizeof m); vik = false; io.regs[AS_STATUS] = 0; since = 0; }       // a reset
            if (!c.menu_open) v.poll();
            poll(&c);
            if (ms % 15 == 0) lay.vsync();
            since += 5;
            if (since > 250) {
                const bool ok = vik ? lay.front == 0x01A00000u && lay.size() == (1024u << 16 | 1280u) && lay.on()
                                    : lay.front >= 0x01500000u && lay.front <= 0x01680000u && (lay.size() & 0xFFFF) == 640 && lay.on();
                if (!ok) { wrong++; *wrong_ms += 5; }
            }
        }
    }
    return wrong;
}

int main()
{
    int ms;
    CHECK_EQ(run(false, &ms), 0);
    const int w = run(true, &ms);                        // the control: without the address in PX_BACK (the app before S20) the fault of the photos is there
    printf("control, no PX_BACK: wrong picture for %d s of 1600 s\n", ms / 1000);
    CHECK(w > 0);

    // the release: the card's RAM and its picture
    for (int card = 0; card < 2; card++) {
        Layer lay; StIo io; io.l = &lay; FakeFs fs; CoreCtx c; char m[80];
        memset(&c, 0, sizeof(c)); c.desc = &atarist_desc; c.io = &io; c.fs = &fs;
        Settings st(atarist_desc.settings, atarist_desc.nsettings, atarist_desc.store, &fs, "", 0);
        st.load(); st.set(st.find("Viking card (at next reset)"), card); c.settings = &st;
        engines_of(&c);
        memset(&io.ddr[0], 0x5A, io.ddr.size());
        atarist_desc.release(&c, m, sizeof m);
        int bad = 0;
        for (uint32_t o = 0; o < 0x40000; o++) bad += io.ddr[AS_W_VIKRAM + o] != (card ? 0x00 : 0x5A);
        for (uint32_t o = 0; o < 0x280000; o++) bad += io.ddr[AS_W_VFB + o] != (card ? 0xFF : 0x5A);
        CHECK_EQ(bad, 0);
        CHECK_EQ(io.ddr[AS_W_VIKRAM - 1], 0x5A); CHECK_EQ(io.ddr[AS_W_VIKRAM + 0x40000], 0x5A); CHECK_EQ(io.ddr[AS_W_VFB + 0x280000], 0x5A);
        CHECK_EQ(io.regs[AS_MISC_CFG] & 8, card ? 8 : 0);
        CHECK_EQ(io.regs[AS_CTRL], 0);
    }

    // MIDI OUT
    {
        Layer lay; StIo io; io.l = &lay; FakeFs fs; CoreCtx c;
        memset(&c, 0, sizeof(c)); c.desc = &atarist_desc; c.io = &io; c.fs = &fs;
        Settings st(atarist_desc.settings, atarist_desc.nsettings, atarist_desc.store, &fs, "", 0);
        st.load(); c.settings = &st; engines_of(&c); c.started = true;
        std::vector<uint8_t> want;
        midi_sent.clear();
        for (int i = 0; i < 1000; i++) { want.push_back((uint8_t)(i * 7)); io.midi.push_back((uint8_t)(i * 7)); }
        for (int i = 0; i < 6; i++) poll(&c);
        CHECK(midi_sent == want);
        CHECK(io.midi.empty());
    }
    DONE("test_viking");
}
