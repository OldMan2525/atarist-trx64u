// The USB half of usb_midi.h for the native tests: what the core's poll sends is recorded, nothing is received.
#include "usb_midi.h"
#include <vector>
std::vector<uint8_t> midi_sent;
int midi_flushes;
void usb_midi_enable(bool) { }
bool usb_midi_attached(void) { return false; }
int  usb_midi_get(uint8_t *, int) { return 0; }
int  usb_midi_avail(void) { return 0; }
void usb_midi_put(uint8_t b) { midi_sent.push_back(b); }
void usb_midi_flush(void) { midi_flushes++; }
int  usb_midi_outs(void) { return 0; }
