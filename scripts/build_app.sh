#!/usr/bin/env bash
# Assemble build/MacTempBar.app from a universal release build (T2.1).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64
bin=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)

app=build/MacTempBar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/MacTempBar" "$app/Contents/MacOS/MacTempBar"
# SensorCore's SwiftPM resource bundle (profiles/*.json), named
# <Product>_SensorCore.bundle per product; Bundle.module finds it at
# Contents/Resources/*.bundle inside the .app.
cp -R "$bin"/*_SensorCore.bundle "$app/Contents/Resources/"
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --deep -s - "$app"
echo "built $app ($(lipo -archs "$app/Contents/MacOS/MacTempBar"))"
