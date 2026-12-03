# USB wireless setup protocol

Observed on an M2026W ("M2020 Series", USB vendor ID `0x04E8`). All commands use the bulk endpoints of the USB printer interface (class 7).

## Capability check (vendor control requests, `bmRequestType 0xC1`)

| bRequest | wValue | Meaning |
|---|---|---|
| `0x02` | 0 | power state |
| `0x99` | 0 | wake up |
| `0xE0` | `0x0100` | capability string, e.g. `...,WSP,IDS,EPMWSP,WPS,WFD,...` |
| `0xE0` | `0x1010` | status string, e.g. `STATUS:READY;CMD:USB,NET,WLN;` |

## Commands

8 bytes: `1B tt op sub 00 00 00 00`, where `tt` is `24` if the capability string contains `IDS`, otherwise `23` (only `24` has been tried on hardware).

| op | sub | Action |
|---|---|---|
| `F0` | 0 / 1 | current settings: size / data |
| `F1` | 0 | start network scan (8-byte reply) |
| `F1` | 2 / 1 | scan result: size / data |
| `F3` | 0 / 1 | link status: size / data |

A size request returns 8 bytes; bytes 4–7 are the length, big endian. The data request then returns XML.

Scan: send `F1 00`, poll the link status until `LINK_STATUS` is `Scanned`, then read with `F1 02` and `F1 01`.

## Writing settings

```
1B tt F2 <length: 3 bytes, big endian> <XML>
```

The printer answers with 8 bytes; success is byte 5 == `02` and byte 7 == `00`.

```xml
<?xml version="1.0" encoding="UTF-8"?><root><PRINTERSETTINGSINFO><INFORMATION>
<SSID current="MyNetwork"/>
<OPMODE current="Infrastructure"/>
<CHANNEL current="6"/>
<SECURITY current="WPA2"/>
<ENCRYPTION current="AES"/>
<WPA_KEY current="..."/>
<AUTH current="WPA2-Personal"/>
<IPSETTINGTYPE current="DHCP"/>
<SELF current="OFF"/>
</INFORMATION></PRINTERSETTINGSINFO></root>
```

(Sent without line breaks; values are XML-escaped.) Leaving out the Wi-Fi Direct element left Wi-Fi Direct enabled on the tested device.

Afterwards poll the link status until `Connected`. Error codes include `SSID_NOT_FOUND`, `INVALID_SECURITY`, `IP_NOT_ALLOCATED` and `WIRED_CONNECTED`.

Note: the current-settings reply contains the Wi-Fi Direct key in clear text. Treat raw dumps as secrets.
