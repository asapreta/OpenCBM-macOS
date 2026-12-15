#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/OpenCBM.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -target "$arch-apple-macos13.0" -parse-as-library Sources/*.swift -o "build/OpenCBM-$arch"
done
lipo -create build/OpenCBM-arm64 build/OpenCBM-x86_64 -output "$app/Contents/MacOS/OpenCBM"
cp Resources/1541.png "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
codesign --force --sign - "$app"
