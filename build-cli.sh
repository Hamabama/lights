#!/bin/bash
# Rebuild and ad-hoc sign Lights.app (the command-line BLE tool).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Lights.app/Contents/MacOS
swiftc -O -o Lights.app/Contents/MacOS/lights lights.swift \
  -framework CoreBluetooth -framework Foundation
codesign --force --sign - Lights.app/Contents/MacOS/lights
codesign --force --sign - Lights.app
echo "Built Lights.app — run with: open -n -W Lights.app --args <command>"
