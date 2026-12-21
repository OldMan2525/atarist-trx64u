// S16: USB-MIDI class driver, see usb_midi.h. Modelled on usb_xinput.cc (registered through the same UsbInterface factory) and on
// usb_ax88772.cc's bulk IN autopipe. Only MIDI IN (device -> core): a keyboard controller. The decoder is at the top, the board code below.
#include <stdint.h>
#include <string.h>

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
#include "usb_midi.h"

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
        m_attached = false;
        if (host && bulk_transaction > 0) { host->free_input_pipe(bulk_transaction); bulk_transaction = 0; }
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
