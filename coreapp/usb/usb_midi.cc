// S16: USB-MIDI class driver, see usb_midi.h. Modelled on usb_xinput.cc (registered through the same UsbInterface factory) and on
// usb_ax88772.cc's bulk IN autopipe. MIDI IN (device -> core) and, since S20,
// MIDI OUT (core -> device). The decoder and the encoder are at the top, the board code below.
#include <stdint.h>
#include <string.h>
#include "usb_midi.h"

// USB-MIDI 1.0, table 4-1: Code Index Number -> MIDI bytes in the packet
static const uint8_t cin_len[16] = { 0, 0, 2, 3, 3, 1, 2, 3, 3, 3, 3, 3, 2, 2, 3, 1 };

int usb_midi_decode(const uint8_t *pkt, int n, uint8_t *out)
{
    int o = 0;
    for (int i = 0; i + 4 <= n; i += 4) {
        int len = cin_len[pkt[i] & 0x0F];               // high nibble = virtual cable: all cables go to the one MIDI IN
        for (int k = 0; k < len; k++) out[o++] = pkt[i + 1 + k];
    }
    return o;
}

// S20: MIDI bytes -> event packets, see usb_midi.h
static int enc_out(UsbMidiEnc *e, uint8_t cin, uint8_t pkt[4])
{
    pkt[0] = cin;
    for (int i = 0; i < 3; i++) pkt[1 + i] = i < e->n ? e->buf[i] : 0;
    e->n = 0;
    return 1;
}

int usb_midi_enc_put(UsbMidiEnc *e, uint8_t b, uint8_t pkt[4])
{
    if (b >= 0xF8) {                                     // real time: one byte, any time, touches nothing
        pkt[0] = 0x0F; pkt[1] = b; pkt[2] = pkt[3] = 0;
        return 1;
    }
    if (b == 0xF7) {                                     // end of SysEx: with the one or two bytes that wait
        if (!e->sysex) return 0;
        e->sysex = 0;
        e->buf[e->n++] = b;
        return enc_out(e, (uint8_t)(4 + e->n), pkt);     // CIN 5, 6, 7 = ends with 1, 2, 3 bytes
    }
    if (b & 0x80) {                                      // a status byte ends whatever was not complete
        e->n = 0; e->sysex = 0; e->status = 0; e->need = 0;
        if (b == 0xF0) { e->sysex = 1; e->buf[e->n++] = b; return 0; }
        if (b == 0xF4 || b == 0xF5) return 0;            // undefined
        e->buf[e->n++] = b;
        if (b == 0xF6) return enc_out(e, 0x05, pkt);     // tune request: one byte
        if (b >= 0xF0) { e->need = b == 0xF2 ? 3 : 2; return 0; }        // F1, F3: 2 bytes, F2: 3; no running status
        e->status = b;
        e->need = (b & 0xE0) == 0xC0 ? 2 : 3;            // C0, D0: 2 bytes
        return 0;
    }
    if (e->sysex) {
        e->buf[e->n++] = b;
        return e->n == 3 ? enc_out(e, 0x04, pkt) : 0;
    }
    if (e->n == 0) {
        if (!e->status) return 0;                        // data with no status: nothing it could belong to
        e->buf[e->n++] = e->status;                      // running status
    }
    e->buf[e->n++] = b;
    if (e->n < e->need) return 0;
    uint8_t s = e->buf[0];
    if (s >= 0xF0) e->need = 0;
    return enc_out(e, s < 0xF0 ? (uint8_t)(s >> 4) : e->n == 3 ? 0x03 : 0x02, pkt);
}

// ---- ring (producer: the USB callback; consumer: the core app's poll) ----
static volatile uint16_t rb_w, rb_r;
static uint8_t rb[1024];
static volatile bool m_enabled, m_attached;

void usb_midi_enable(bool on) { m_enabled = on; if (!on) rb_r = rb_w; }
bool usb_midi_attached(void) { return m_attached; }
int  usb_midi_avail(void) { return (uint16_t)(rb_w - rb_r) & 1023; }
int  usb_midi_get(uint8_t *buf, int max)
{
    int n = 0;
    while (n < max && rb_r != rb_w) { buf[n++] = rb[rb_r]; rb_r = (rb_r + 1) & 1023; }
    return n;
}
static void rb_put(const uint8_t *b, int n)
{
    for (int i = 0; i < n; i++) {
        uint16_t nw = (rb_w + 1) & 1023;
        if (nw == rb_r) return;                          // full: drop (a stuck consumer must not block the USB engine)
        rb[rb_w] = b[i]; rb_w = nw;
    }
}

#ifndef USB_MIDI_NATIVE_TEST
#include <stdio.h>
#include "usb_base.h"
#include "usb_device.h"

// ---- S20: the devices that take MIDI OUT. The pipe is a copy of its own: a device that is pulled out while a packet is under way leaves no pointer
// into the deleted driver behind (bulk_out uses only the pipe's numbers), the transfer just fails.
#define MIDI_OUTS 4
struct MidiOut { volatile bool on; struct t_pipe pipe; UsbBase *host; const void *owner; uint8_t fails; };
static MidiOut m_out[MIDI_OUTS];
static UsbMidiEnc m_enc;
alignas(4) static uint8_t m_obuf[64];
static int m_olen;

int usb_midi_outs(void)
{
    int n = 0;
    for (int i = 0; i < MIDI_OUTS; i++) n += m_out[i].on;
    return n;
}

void usb_midi_flush(void)
{
    if (!m_olen) return;
    for (int i = 0; i < MIDI_OUTS; i++) {
        MidiOut &o = m_out[i];
        if (!o.on) continue;
        // in pieces the endpoint takes (full speed: 64, low-end devices 8 .. 32), 50 ms a try: a device that hangs must not stop the core's poll for long
        const int step = o.pipe.MaxTrans >= sizeof(m_obuf) || o.pipe.MaxTrans < 4 ? (int)sizeof(m_obuf) : (o.pipe.MaxTrans & ~3);
        for (int p = 0; p < m_olen && o.on; p += step) {
            const int n = m_olen - p < step ? m_olen - p : step;
            if (o.host->bulk_out(&o.pipe, m_obuf + p, n, 400) == n) {
                o.fails = 0;
            } else if (++o.fails >= 3) {
                printf("[midi] OUT: the device does not take the data, switched off until it is plugged in again\n");
                o.on = false;
            }
        }
    }
    m_olen = 0;
}

void usb_midi_put(uint8_t b)
{
    if (usb_midi_enc_put(&m_enc, b, m_obuf + m_olen)) {
        m_olen += 4;
        if (m_olen == (int)sizeof(m_obuf)) usb_midi_flush();
    }
}

class UsbMidiDriver : public UsbDriver
{
    UsbBase *host;
    UsbDevice *device;
    struct t_pipe bpipe;
    int bulk_transaction;
    alignas(4) uint8_t data[64];
public:
    static UsbDriver *test_driver(UsbInterface *intf);
    UsbMidiDriver(UsbInterface *intf) : UsbDriver(intf), host(NULL), device(NULL), bulk_transaction(0) {}
    ~UsbMidiDriver() {}

    void install(UsbInterface *intf)
    {
        UsbDevice *dev = intf->getParentDevice();
        printf("Installing USB MIDI '%s %s'\n", dev->manufacturer, dev->product);
        host = dev->host;
        device = dev;
        dev->set_configuration(dev->get_device_config()->config_value);
        dev->set_interface(intf->getInterfaceDescriptor()->interface_number, intf->getInterfaceDescriptor()->alternate_setting);
        struct t_endpoint_descriptor *bin = intf->find_endpoint(0x82);   // bulk IN (some devices use interrupt IN: 0x83)
        if (!bin) bin = intf->find_endpoint(0x83);
        struct t_endpoint_descriptor *bout = intf->find_endpoint(0x02);  // S20: bulk OUT, or interrupt OUT
        if (!bout) bout = intf->find_endpoint(0x03);
        for (int i = 0; bout && i < MIDI_OUTS; i++) {
            if (m_out[i].on || m_out[i].owner) continue;
            memset(&m_out[i], 0, sizeof(m_out[i]));
            host->initialize_pipe(&m_out[i].pipe, device, bout);
            m_out[i].host = host;
            m_out[i].owner = this;
            m_out[i].on = true;
            printf("[midi] MIDI OUT to '%s'\n", dev->product);
            break;
        }
        if (!bin) { printf("[midi] no IN endpoint\n"); return; }
        host->initialize_pipe(&bpipe, device, bin);
        bpipe.Interval = 8;                                // 1 ms (units of 125 us): a note is late by at most 1 ms
        uint16_t mp = bin->max_packet_size;
        if (mp == 0 || mp > sizeof(data)) mp = sizeof(data);
        bpipe.Length = mp;
        bpipe.MaxTrans = mp;
        bpipe.buffer = data;
        bulk_transaction = host->allocate_input_pipe(&bpipe, callback, this);
        if (bulk_transaction <= 0) { printf("[midi] no input pipe\n"); return; }
        m_attached = true;
        host->resume_input_pipe(bulk_transaction);
    }
    void disable(void)
    {
        for (int i = 0; i < MIDI_OUTS; i++) {
            if (m_out[i].owner == this) { m_out[i].on = false; m_out[i].owner = NULL; }
        }
        if (host && bulk_transaction > 0) { host->free_input_pipe(bulk_transaction); bulk_transaction = 0; m_attached = false; }
    }
    void poll(void) {}
    static void callback(void *object) { ((UsbMidiDriver *)object)->handler(); }
    void handler()
    {
        int n = host->getReceivedLength(bulk_transaction);
        if (n > 0 && m_enabled) {
            uint8_t out[48];
            int k = usb_midi_decode(data, n > 64 ? 64 : n, out);
            rb_put(out, k);
        }
        host->resume_input_pipe(bulk_transaction);
    }
};

UsbDriver *UsbMidiDriver::test_driver(UsbInterface *intf)
{
    const struct t_interface_descriptor *d = intf->getInterfaceDescriptor();
    if (!m_enabled || d->interface_class != 0x01 || d->sub_class != 0x03) return NULL;   // Audio / MIDIStreaming
    printf("** USB MIDI device found\n");
    return new UsbMidiDriver(intf);
}

FactoryRegistrator<UsbInterface *, UsbDriver *> midi_tester(UsbInterface::getUsbDriverFactory(), UsbMidiDriver::test_driver);
#endif
