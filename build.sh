#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=dist/MMM.app/Contents
mkdir -p "$app/MacOS" "$app/Resources" work/module-cache
cp Info.plist "$app/"
cp Assets/catalog.json Assets/MMM.icns "$app/Resources/"
xcrun clang -target arm64-apple-macos14 -O2 -c Sources/Readers.c -o work/Readers.o
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -O -module-cache-path work/module-cache -import-objc-header Sources/Readers.h Sources/*.swift work/Readers.o -framework IOKit -o "$app/MacOS/MMM"
codesign --force --sign - dist/MMM.app
