#include "usb.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SAMSUNG_VID 0x04E8
#define PRINTER_CLASS 7

struct UsbPrinter {
    IOUSBDeviceInterface300 **dev;
    IOUSBInterfaceInterface300 **intf;
    UInt8 pipeIn, pipeOut, ifNum, alt;
    char name[128];
};

static void **query(io_service_t service, CFUUIDRef type, CFUUIDRef iid) {
    IOCFPlugInInterface **plug = NULL;
    SInt32 score = 0;
    void **result = NULL;
    if (IOCreatePlugInInterfaceForService(service, type, kIOCFPlugInInterfaceID, &plug, &score) != kIOReturnSuccess || !plug)
        return NULL;
    (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(iid), (LPVOID *)&result);
    IODestroyPlugInInterface(plug);
    return result;
}

static int find_pipes(UsbPrinter *p) {
    UInt8 count = 0;
    p->pipeIn = p->pipeOut = 0;
    (*p->intf)->GetNumEndpoints(p->intf, &count);
    for (UInt8 i = 1; i <= count; i++) {
        UInt8 dir, num, type, interval;
        UInt16 size;
        if ((*p->intf)->GetPipeProperties(p->intf, i, &dir, &num, &type, &size, &interval) != kIOReturnSuccess) continue;
        if (type != kUSBBulk) continue;
        if (dir == kUSBIn && !p->pipeIn) p->pipeIn = i;
        if (dir == kUSBOut && !p->pipeOut) p->pipeOut = i;
    }
    return p->pipeIn && p->pipeOut;
}

static int open_printer_interface(UsbPrinter *p, char *err, int errlen) {
    IOUSBFindInterfaceRequest req = { PRINTER_CLASS, kIOUSBFindInterfaceDontCare,
                                      kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare };
    io_iterator_t it = 0;
    if ((*p->dev)->CreateInterfaceIterator(p->dev, &req, &it) != kIOReturnSuccess) return 0;
    io_service_t s;
    int ok = 0;
    while (!ok && (s = IOIteratorNext(it))) {
        p->intf = (IOUSBInterfaceInterface300 **)query(s, kIOUSBInterfaceUserClientTypeID, kIOUSBInterfaceInterfaceID300);
        IOObjectRelease(s);
        if (!p->intf) continue;
        IOReturn r = (*p->intf)->USBInterfaceOpen(p->intf);
        if (r == kIOReturnSuccess) {
            (*p->intf)->GetInterfaceNumber(p->intf, &p->ifNum);
            ok = find_pipes(p);
            // Manche Drucker haben den bidirektionalen Modus als zweite Einstellung.
            for (UInt8 a = 0; !ok && a < 3; a++) {
                if ((*p->intf)->SetAlternateInterface(p->intf, a) == kIOReturnSuccess) ok = find_pipes(p);
            }
            (*p->intf)->GetAlternateSetting(p->intf, &p->alt);
            if (!ok) {
                snprintf(err, errlen, "Der Drucker bietet keinen bidirektionalen USB-Kanal.");
                (*p->intf)->USBInterfaceClose(p->intf);
            }
        } else if (r == kIOReturnExclusiveAccess) {
            snprintf(err, errlen, "Der Drucker ist belegt. Bitte laufende Druckauftraege abbrechen und erneut versuchen.");
        } else {
            snprintf(err, errlen, "USB-Schnittstelle laesst sich nicht oeffnen (0x%08x).", r);
        }
        if (!ok) { (*p->intf)->Release(p->intf); p->intf = NULL; }
    }
    IOObjectRelease(it);
    return ok;
}

UsbPrinter *usbp_open(char *err, int errlen) {
    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    io_iterator_t it = 0;
    snprintf(err, errlen, "Kein Samsung-Drucker am USB gefunden. Ist das Kabel eingesteckt und der Drucker an?");
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) != kIOReturnSuccess) return NULL;
    io_service_t s;
    UsbPrinter *found = NULL;
    while (!found && (s = IOIteratorNext(it))) {
        IOUSBDeviceInterface300 **dev =
            (IOUSBDeviceInterface300 **)query(s, kIOUSBDeviceUserClientTypeID, kIOUSBDeviceInterfaceID300);
        UInt16 vid = 0;
        if (dev) (*dev)->GetDeviceVendor(dev, &vid);
        if (dev && vid == SAMSUNG_VID) {
            UsbPrinter *p = calloc(1, sizeof *p);
            p->dev = dev;
            CFStringRef n = IORegistryEntryCreateCFProperty(s, CFSTR("USB Product Name"), kCFAllocatorDefault, 0);
            if (n) { CFStringGetCString(n, p->name, sizeof p->name, kCFStringEncodingUTF8); CFRelease(n); }
            if (open_printer_interface(p, err, errlen)) found = p;
            else { (*dev)->Release(dev); free(p); }
        } else if (dev) {
            (*dev)->Release(dev);
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return found;
}

void usbp_close(UsbPrinter *p) {
    if (!p) return;
    if (p->intf) { (*p->intf)->USBInterfaceClose(p->intf); (*p->intf)->Release(p->intf); }
    if (p->dev) (*p->dev)->Release(p->dev);
    free(p);
}

const char *usbp_name(UsbPrinter *p) { return p->name; }

static int control(UsbPrinter *p, uint8_t type, uint8_t request, uint16_t value, uint16_t index, uint8_t *buf, int len) {
    IOUSBDevRequestTO r;
    memset(&r, 0, sizeof r);
    memset(buf, 0, len);
    r.bmRequestType = type;
    r.bRequest = request;
    r.wValue = value;
    r.wIndex = index;
    r.wLength = (UInt16)len;
    r.pData = buf;
    r.noDataTimeout = 5000;
    r.completionTimeout = 5000;
    IOReturn res = (*p->intf)->ControlRequestTO(p->intf, 0, &r);
    return res == kIOReturnSuccess ? (int)r.wLenDone : -1;
}

int usbp_device_id(UsbPrinter *p, char *buf, int len) {
    uint8_t raw[1024];
    int n = control(p, 0xA1, 0, 0, (uint16_t)((p->ifNum << 8) | p->alt), raw, sizeof raw);
    if (n < 2) return -1;
    int total = ((raw[0] << 8) | raw[1]) - 2;
    if (total > n - 2) total = n - 2;
    if (total > len - 1) total = len - 1;
    if (total < 0) return -1;
    memcpy(buf, raw + 2, total);
    buf[total] = 0;
    return total;
}

int usbp_vendor_in(UsbPrinter *p, uint8_t request, uint16_t value, uint8_t *buf, int len) {
    return control(p, 0xC1, request, value, 0, buf, len);
}

int usbp_write(UsbPrinter *p, const uint8_t *buf, int len) {
    IOReturn r = (*p->intf)->WritePipeTO(p->intf, p->pipeOut, (void *)buf, (UInt32)len, 5000, 10000);
    if (r != kIOReturnSuccess) { (*p->intf)->ClearPipeStallBothEnds(p->intf, p->pipeOut); return -1; }
    return len;
}

int usbp_read(UsbPrinter *p, uint8_t *buf, int len) {
    UInt32 n = (UInt32)len;
    IOReturn r = (*p->intf)->ReadPipeTO(p->intf, p->pipeIn, buf, &n, 8000, 15000);
    if (r != kIOReturnSuccess) { (*p->intf)->ClearPipeStallBothEnds(p->intf, p->pipeIn); return -1; }
    return (int)n;
}
