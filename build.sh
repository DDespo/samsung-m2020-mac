#!/bin/sh
# Baut "Samsung WLAN.app" (benoetigt die Xcode Command Line Tools).
set -eu
cd "$(dirname "$0")"
APP="build/Samsung WLAN.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"

xcrun clang -c -O2 -Wall -mmacosx-version-min=14.0 Sources/usb.c -o build/usb.o
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    -import-objc-header Sources/usb.h Sources/*.swift build/usb.o \
    -framework IOKit -framework CoreFoundation -o "$APP/Contents/MacOS/SamsungWLAN"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>SamsungWLAN</string>
  <key>CFBundleIdentifier</key><string>local.samsungwlan</string>
  <key>CFBundleName</key><string>Samsung WLAN</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$APP"
echo "Fertig: $PWD/$APP"
