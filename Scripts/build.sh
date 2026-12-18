#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/OpenCBM.app
resources="$app/Contents/Resources"
sdk=$(xcrun --sdk macosx --show-sdk-path)
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$resources"
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -sdk "$sdk" -target "$arch-apple-macos13.0" \
    -parse-as-library Sources/*.swift -o "build/OpenCBM-$arch"
done
lipo -create build/OpenCBM-arm64 build/OpenCBM-x86_64 -output "$app/Contents/MacOS/OpenCBM"
iconset=$(mktemp -d "${TMPDIR:-/tmp}/opencbm-icon.XXXXXXXX")
trap 'rm -rf "$iconset"' EXIT
mkdir "$iconset/AppIcon.iconset"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    pixels=$((size * scale))
    suffix=
    if [[ "$scale" == 2 ]]; then suffix=@2x; fi
    sips -s format png -z "$pixels" "$pixels" Resources/AppIcon.webp \
      --out "$iconset/AppIcon.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$iconset/AppIcon.iconset" -o "$resources/AppIcon.icns"
for artwork in Resources/1541.png Resources/*.webp; do
  if [[ "$artwork" != Resources/AppIcon.webp ]]; then cp "$artwork" "$resources/"; fi
done
cp Resources/Info.plist "$app/Contents/"

if [[ "${BUNDLE_ENGINE:-0}" == 1 ]]; then
  for arch in arm64 x86_64; do
    for folder in bin lib; do
      ditto -x -k "build/engine-$arch/$folder.zip" "build/engine-$arch/$folder"
    done
  done

  mkdir -p "$resources/bin" "$resources/lib" "$resources/EngineSource"
  for file in bin/cbmctrl bin/d64copy bin/cbmcopy bin/cbmformat lib/libopencbm.dylib lib/libopencbm-xum1541.dylib \
              lib/libopencbm-xu1541.dylib lib/libusb-1.0.0.dylib; do
    lipo -create "build/engine-arm64/$file" "build/engine-x86_64/$file" -output "$resources/$file"
    lipo "$resources/$file" -verify_arch arm64 x86_64
    codesign --force --sign - "$resources/$file"
  done
  cmp build/engine-arm64/lib/clean-head.bin build/engine-x86_64/lib/clean-head.bin
  cp build/engine-arm64/lib/clean-head.bin "$resources/"
  ditto -x -k build/engine-arm64/sources.zip "$resources/EngineSource"
fi

codesign --force --sign - "$app"
lipo "$app/Contents/MacOS/OpenCBM" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$app"
