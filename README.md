# Samsung M2020/M2026W on current Macs

Keeps a Samsung Xpress M2026W (it identifies itself as "M2020 Series") usable on Apple Silicon Macs, where Samsung's Intel-only software no longer helps:

1. **Printing without a Samsung driver** (`setup-printer.sh`)
2. **Wi-Fi setup over USB, without Windows** (native macOS app "Samsung WLAN"; its interface is in German)

*Deutsch: Drucken vom Mac ohne Samsung-Treiber und eine kleine App, die das WLAN des Druckers per USB neu einrichtet – ganz ohne Windows-Rechner.*

> Unofficial hobby project, not affiliated with or endorsed by Samsung or HP. No warranty. Writing settings could leave your printer disconnected from Wi-Fi; have a fallback.

## Status

Tested with one M2026W on macOS 27 (Apple Silicon).

| Feature | State |
|---|---|
| Printing over Wi-Fi via the script's method | works |
| `setup-printer.sh` run as a whole | its steps were done by hand; the script itself is not fully tested |
| Reading settings and scanning networks over USB | works |
| Writing Wi-Fi settings over USB | works when re-sending the current WPA2 network |
| Switching to a different network | not tested yet |
| Open networks, WPA/WPA2 mixed mode | not tested |
| WEP, WPA3-only | not supported |
| Other Samsung models | unknown – reports welcome |

## Printing

```sh
sh setup-printer.sh                 # finds the printer via Bonjour
sh setup-printer.sh printer.local   # or pass host name / IP
```

Why a script? On the tested printer `lpadmin -m everywhere` fails. The printer reports some web URLs with an unbracketed IPv6 address, which is the likely cause. Calling macOS's `ipp2ppd` directly produces a working AirPrint (URF) queue. It relies on PPD files, which CUPS has deprecated, so a future macOS may break it.

## Wi-Fi setup app

Requires the Xcode Command Line Tools and macOS 14 or later.

```sh
sh build.sh
open "build/Samsung WLAN.app"
```

Connect the printer with a USB cable, then:

1. **Drucker lesen** – read the current settings
2. **Netzwerke suchen** – let the printer scan (2.4 GHz only)
3. **Auf Drucker übertragen** – send network name and password

The password goes to the printer over USB only and is not stored by the app. The printer's web interface password is not asked for.

Command line (read-only):

```sh
B="build/Samsung WLAN.app/Contents/MacOS/SamsungWLAN"
"$B" --selftest           # tests against a simulated printer
"$B" --diagnose --scan    # query a connected printer, passwords masked
```

Diagnose output still contains network names, IP and device names. Remove them before posting it in an issue.

## How it works

See [PROTOCOL.md](PROTOCOL.md). The protocol was reconstructed for interoperability by static analysis of Samsung's old macOS wireless setup utility. No Samsung code or binaries are included.

## License

[MIT](LICENSE)
