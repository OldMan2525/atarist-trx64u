// S20: the encoder MIDI bytes -> USB-MIDI event packets: known messages, and random streams through encoder and decoder (the bytes must come back, running
// status written out, real-time bytes in between).      g++ -DUSB_MIDI_NATIVE_TEST -I upstream/app/lib test_usb_midi_out.cc upstream/app/lib/usb_midi.cc
#include "usb_midi.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vector>
typedef std::vector<uint8_t> V;
static int bad, n;
static V enc(const V &in) { UsbMidiEnc e; memset(&e, 0, sizeof e); V o; uint8_t p[4]; for (uint8_t b : in) if (usb_midi_enc_put(&e, b, p)) o.insert(o.end(), p, p + 4); return o; }
static void is(const char *w, const V &in, const V &want) { V g = enc(in); n++; if (g != want) { bad++; printf("FAIL %s:", w); for (uint8_t b : g) printf(" %02x", b); printf("\n"); } }
int main() {
    is("note on", {0x90, 0x3C, 0x7F}, {0x09, 0x90, 0x3C, 0x7F});
    is("running status", {0x93, 1, 2, 3, 4}, {0x09, 0x93, 1, 2, 0x09, 0x93, 3, 4});
    is("program, pressure", {0xC5, 9, 10, 0xD1, 7}, {0x0C, 0xC5, 9, 0, 0x0C, 0xC5, 10, 0, 0x0D, 0xD1, 7, 0});
    is("clock inside a note", {0x80, 0x3C, 0xF8, 0x40}, {0x0F, 0xF8, 0, 0, 0x08, 0x80, 0x3C, 0x40});
    is("sysex 3n", {0xF0, 1, 2, 3, 4, 0xF7}, {0x04, 0xF0, 1, 2, 0x07, 3, 4, 0xF7});
    is("sysex end 1", {0xF0, 1, 2, 0xF7}, {0x04, 0xF0, 1, 2, 0x05, 0xF7, 0, 0});
    is("sysex end 2", {0xF0, 0xF7}, {0x06, 0xF0, 0xF7, 0});
    is("clock inside sysex", {0xF0, 1, 0xFE, 2, 3, 0xF7}, {0x0F, 0xFE, 0, 0, 0x04, 0xF0, 1, 2, 0x06, 3, 0xF7, 0});
    is("common", {0xF1, 5, 0xF2, 1, 2, 0xF3, 7, 0xF6}, {0x02, 0xF1, 5, 0, 0x03, 0xF2, 1, 2, 0x02, 0xF3, 7, 0, 0x05, 0xF6, 0, 0});
    is("common ends running status", {0x90, 1, 2, 0xF3, 7, 3, 4}, {0x09, 0x90, 1, 2, 0x02, 0xF3, 7, 0});
    is("stray data, stray F7, undefined", {1, 2, 0xF7, 0xF4, 3, 0xF5}, {});
    is("status cuts a message", {0x90, 1, 0xB0, 7, 100}, {0x0B, 0xB0, 7, 100});
    is("status cuts a sysex", {0xF0, 1, 0x90, 1, 2}, {0x09, 0x90, 1, 2});
    srand(1);
    for (int r = 0; r < 20000; r++) {                                   // well-formed streams
        V in, want; int st = -1;
        for (int k = 0; k < 12; k++) {
            int c = rand() % 10; V m;
            if (c < 7) { int s = 0x80 + rand() % 0x70; int two = (s & 0xE0) != 0xC0; m = {(uint8_t)s, (uint8_t)(rand() & 127)}; if (two) m.push_back(rand() & 127);
                want.insert(want.end(), m.begin(), m.end()); if (s == st && rand() % 2) m.erase(m.begin()); st = s; }
            else if (c == 7) { m = {0xF0}; for (int j = rand() % 9; j; j--) m.push_back(rand() & 127); m.push_back(0xF7); want.insert(want.end(), m.begin(), m.end()); st = -1; }
            else if (c == 8) { m = {0xF2, (uint8_t)(rand() & 127), (uint8_t)(rand() & 127)}; want.insert(want.end(), m.begin(), m.end()); st = -1; }
            else { m = {(uint8_t)(rand() % 2 ? 0xF8 : 0xFE)}; want.push_back(m[0]); }
            in.insert(in.end(), m.begin(), m.end());
        }
        V p = enc(in), got(p.size() + 4); int len = 0;
        for (size_t i = 0; i + 4 <= p.size(); i += 64) { size_t c = p.size() - i < 64 ? p.size() - i : 64; len += usb_midi_decode(&p[i], (int)c, &got[len]); }
        got.resize(len); n++; if (got != want) { if (!bad++) printf("FAIL random stream %d\n", r); }
    }
    printf("usb midi out: %d cases, %d failed: %s\n", n, bad, bad ? "FAIL" : "PASS"); return bad != 0;
}
