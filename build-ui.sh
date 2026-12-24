#!/bin/bash
# Rebuild and ad-hoc sign LightsControl.app (the SwiftUI control panel).
set -euo pipefail
cd "$(dirname "$0")"
APP=LightsControl.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -swift-version 5 \
  -o "$APP/Contents/MacOS/LightsControl" LightsUI.swift \
  -framework SwiftUI -framework AppKit -framework CoreBluetooth -framework Combine
if [ -f AppIcon.icns ]; then
  cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LightsControl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.lights.ctl</string>
    <key>CFBundleName</key>
    <string>Lights Control</string>
    <key>CFBundleDisplayName</key>
    <string>Lights Control</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Connect to and control the Bluetooth Christmas lights.</string>
    <key>NSBluetoothPeripheralUsageDescription</key>
    <string>Connect to and control the Bluetooth Christmas lights.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP/Contents/MacOS/LightsControl"
codesign --force --sign - "$APP"
echo "Built LightsControl.app — launch with: open LightsControl.app"
