// S16: native test of the USB-MIDI decoder and ring: g++ -DUSB_MIDI_NATIVE_TEST -o t test_usb_midi.cc && ./t
#define USB_MIDI_NATIVE_TEST
#include "usb_midi.cc"
#include <stdio.h>
int main()
{
    int fail = 0;
    // note on C4 vel 100 (CIN 9), CC 64 (CIN B), program change (CIN C, 2 bytes), sysex start+end (CIN 4, 6), real-time clock (CIN F), padding (CIN 0)
    const uint8_t p[] = { 0x09,0x90,0x3C,0x64, 0x0B,0xB0,0x40,0x7F, 0x0C,0xC0,0x05,0x00, 0x04,0xF0,0x7E,0x7F, 0x06,0x09,0xF7,0x00, 0x1F,0xF8,0,0, 0x00,0,0,0 };
    const uint8_t want[] = { 0x90,0x3C,0x64, 0xB0,0x40,0x7F, 0xC0,0x05, 0xF0,0x7E,0x7F, 0x09,0xF7, 0xF8 };
    uint8_t out[64];
    int n = usb_midi_decode(p, sizeof(p), out);
    if (n != (int)sizeof(want) || memcmp(out, want, n)) { printf("decode FAIL n=%d\n", n); fail++; }
    m_enabled = true; rb_put(out, n);
    uint8_t g[64]; int k = usb_midi_get(g, 5); k += usb_midi_get(g + 5, 64);
    if (k != n || memcmp(g, want, n) || usb_midi_avail()) { printf("ring FAIL\n"); fail++; }
    for (int i = 0; i < 2000; i++) rb_put(out, 1);      // overflow drops, never wraps onto unread data
    if (usb_midi_avail() != 1023) { printf("overflow FAIL %d\n", usb_midi_avail()); fail++; }
    printf("test usb_midi: %s\n", fail ? "FAIL" : "PASS");
    return fail;
}
