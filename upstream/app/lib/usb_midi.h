// S16: USB-MIDI class driver (USB Audio class 1, MIDIStreaming subclass 3: class-compliant keyboards such as the Alesis Q49).
// Board code (RISC-V application), beside usb_xinput.cc in coreapp/src. The decoder (usb_midi_decode) is plain C++ and tested natively.
#ifndef COREAPP_USB_MIDI_H
#define COREAPP_USB_MIDI_H

#include <stdint.h>

// The switch: the driver claims a MIDIStreaming interface only while enabled (a core with a MIDI port turns it on in its init, off in
// its release). Off is the default and the host app's state: the interface stays unclaimed, as before.
void usb_midi_enable(bool on);
bool usb_midi_attached(void);
// MIDI bytes received since the last call (running status as the device sent it), at most `max`. 0 = none.
int  usb_midi_get(uint8_t *buf, int max);
// Peek count, so a consumer can take only what its sink has room for.
int  usb_midi_avail(void);
// USB-MIDI 1.0 event packets (4 bytes each) -> MIDI bytes; returns the number of bytes written to out (out must hold 3 * n / 4).
int  usb_midi_decode(const uint8_t *pkt, int n, uint8_t *out);

#endif
