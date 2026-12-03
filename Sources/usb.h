// Minimaler USB-Zugriff auf einen Samsung-Drucker (IOKit).
#ifndef USB_H
#define USB_H
#include <stdint.h>

typedef struct UsbPrinter UsbPrinter;

// Oeffnet den ersten Samsung-Drucker am USB. NULL bei Fehler, Text in err.
UsbPrinter *usbp_open(char *err, int errlen);
void usbp_close(UsbPrinter *p);
const char *usbp_name(UsbPrinter *p);

// IEEE-1284 Device-ID. Rueckgabe: Anzahl Zeichen, <0 bei Fehler.
int usbp_device_id(UsbPrinter *p, char *buf, int len);
// Vendor-Request (bmRequestType 0xC1, Richtung Geraet -> Mac).
int usbp_vendor_in(UsbPrinter *p, uint8_t request, uint16_t value, uint8_t *buf, int len);
// Bulk-Transfer. Rueckgabe: Anzahl Bytes, <0 bei Fehler.
int usbp_write(UsbPrinter *p, const uint8_t *buf, int len);
int usbp_read(UsbPrinter *p, uint8_t *buf, int len);

#endif
