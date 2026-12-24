#!/bin/bash
# Rebuild and ad-hoc sign LightsControl.app (the SwiftUI control panel).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p LightsControl.app/Contents/MacOS
swiftc -O -parse-as-library -swift-version 5 \
  -o LightsControl.app/Contents/MacOS/LightsControl LightsUI.swift \
  -framework SwiftUI -framework AppKit -framework CoreBluetooth -framework Combine
codesign --force --sign - LightsControl.app/Contents/MacOS/LightsControl
codesign --force --sign - LightsControl.app
echo "Built LightsControl.app — launch with: open LightsControl.app"
