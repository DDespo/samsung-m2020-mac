#!/bin/sh
# Richtet den Samsung M2026W (meldet sich als "M2020 Series") ohne Samsung-Treiber
# als AirPrint-Drucker auf dem Mac ein.
# Aufruf:  sh setup-printer.sh [hostname-oder-ip]
set -eu

QUEUE=Samsung_M2026W_AirPrint

# Adresse: Argument, sonst per Bonjour suchen
if [ $# -ge 1 ]; then
    HOST=$1
else
    HOST=$(ippfind -T 8 _ipp._tcp --txt-ty 'M2020' --exec echo '{service_hostname}' \; | head -n 1)
    HOST=${HOST%.}
fi
[ -n "$HOST" ] || { echo "Drucker nicht gefunden. Ist er an und im selben WLAN?" >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# "lpadmin -m everywhere" scheitert bei diesem Drucker, ipp2ppd direkt funktioniert.
/System/Library/Printers/Libraries/ipp2ppd "ipp://$HOST/ipp/print" everywhere > "$TMP/drucker.ppd"
grep -q 'image/urf' "$TMP/drucker.ppd" || { echo "Keine gueltige PPD erhalten." >&2; exit 1; }

lpadmin -p "$QUEUE" -D "Samsung M2026W (AirPrint)" \
    -v "ipp://$HOST/ipp/print" -P "$TMP/drucker.ppd" \
    -o printer-is-shared=false -o PageSize=A4 -E

echo "Fertig: $QUEUE ($HOST)"
