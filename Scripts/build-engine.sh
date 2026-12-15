#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

opencbm_version=0.4.99.104
libusb_version=1.0.30
host_arch=$(uname -m)
target_arch=${1:-$host_arch}
case "$target_arch" in
  arm64|x86_64) ;;
  *) printf 'Unsupported engine architecture: %s\n' "$target_arch" >&2; exit 1 ;;
esac
work="$PWD/build/engine-$target_arch"
downloads="$work/sources"
mkdir -p "$downloads" "$work/bin" "$work/lib"
export MACOSX_DEPLOYMENT_TARGET=13.0
export CC="clang -arch $target_arch"
configure_target=()
if [[ "$target_arch" != "$host_arch" ]]; then
  build=$host_arch
  host=$target_arch
  [[ "$build" != arm64 ]] || build=aarch64
  [[ "$host" != arm64 ]] || host=aarch64
  configure_target=(--build="$build-apple-darwin" --host="$host-apple-darwin")
fi

fetch() {
  local url=$1 expected=$2 dest=$3
  curl --fail --location --retry 3 --silent --show-error "$url" --output "$dest"
  printf '%s  %s\n' "$expected" "$dest" | shasum -a 256 --check
}

fetch "https://github.com/OpenCBM/OpenCBM/archive/refs/tags/v$opencbm_version.tar.gz" \
  5499cd1143b4a246d6d7e93b94efbdf31fda0269d939d227ee5bcc0406b5056a \
  "$downloads/OpenCBM-$opencbm_version.tar.gz"
fetch "https://github.com/libusb/libusb/releases/download/v$libusb_version/libusb-$libusb_version.tar.bz2" \
  fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf \
  "$downloads/libusb-$libusb_version.tar.bz2"

mkdir -p "$work/libusb-src" "$work/opencbm-src"
tar -xf "$downloads/libusb-$libusb_version.tar.bz2" -C "$work/libusb-src" --strip-components=1
tar -xf "$downloads/OpenCBM-$opencbm_version.tar.gz" -C "$work/opencbm-src" --strip-components=1
(
  cd "$work/libusb-src"
  ./configure --prefix="$work/usb-prefix" --disable-static ${configure_target[@]+"${configure_target[@]}"}
  make -j "$(sysctl -n hw.ncpu)"
  make install
)
export PKG_CONFIG_PATH="$work/usb-prefix/lib/pkgconfig"
(
  cd "$work/opencbm-src"
  make -f LINUX/Makefile PREFIX="$work/cbm-prefix" CC="$CC" LDCONFIG= opencbm plugin-xum1541 plugin-xu1541
)

for tool in cbmctrl d64copy cbmcopy cbmformat; do
  cp "$work/opencbm-src/opencbm/$tool/$tool" "$work/bin/"
done
cp -L "$work/opencbm-src/opencbm/lib/libopencbm.dylib" "$work/lib/"
for plugin in xum1541 xu1541; do
  cp -L "$work/opencbm-src/opencbm/lib/plugin/$plugin/libopencbm-$plugin.dylib" "$work/lib/"
done
cp -L "$work/usb-prefix/lib/libusb-1.0.0.dylib" "$work/lib/"
cp "$work/opencbm-src/opencbm/COPYING" "$downloads/OpenCBM-COPYING"
cp "$work/libusb-src/COPYING" "$downloads/libusb-COPYING"

# Upstream dylib IDs and links contain build-machine paths.
for file in "$work/lib/"*.dylib; do
  install_name_tool -id "@loader_path/${file##*/}" "$file"
done
for file in "$work/bin/"* "$work/lib/"*.dylib; do
  while IFS= read -r dependency; do
    case "${dependency##*/}" in
      libopencbm*.dylib) replacement=libopencbm.dylib ;;
      libusb-1.0*.dylib) replacement=libusb-1.0.0.dylib ;;
      *) continue ;;
    esac
    if [[ "$file" == "$work/bin/"* ]]; then
      relocated="@loader_path/../lib/$replacement"
    else
      relocated="@loader_path/$replacement"
    fi
    install_name_tool -change "$dependency" "$relocated" "$file"
  done < <(otool -L "$file" | awk 'NR > 1 {print $1}')
  lipo "$file" -verify_arch "$target_arch"
  codesign --force --sign - "$file"
done

if [[ "$target_arch" == "$host_arch" ]]; then
for tool in cbmctrl d64copy cbmcopy cbmformat; do
  "$work/bin/$tool" --help
done
python3 - "$work/lib" <<'PY'
import ctypes
import pathlib
import sys

libs = pathlib.Path(sys.argv[1])
for filename in ("libopencbm.dylib", "libopencbm-xum1541.dylib", "libopencbm-xu1541.dylib"):
    ctypes.CDLL(str(libs / filename))
    print(f"Loaded {filename}")
PY
fi

cat > "$work/clean-head.cfg" <<'CFG'
MEMORY { DRIVE: start = $0500, size = $0100, file = %O, fill = yes; }
SEGMENTS { CODE: load = DRIVE, type = ro; }
CFG
ca65 -o "$work/clean-head.o" Scripts/clean-head.s
ld65 -C "$work/clean-head.cfg" -o "$work/lib/clean-head.bin" "$work/clean-head.o"
cat > "$work/clean-head-test.cfg" <<'CFG'
MEMORY {
  HEADER: start = $0000, size = $000C, file = %O;
  CODE: start = $2000, size = $1000, file = %O;
}
SEGMENTS {
  HEADER: load = HEADER, type = ro;
  CODE: load = CODE, type = ro;
}
CFG
cp Tests/clean-head.s "$work/clean-head-test.s"
(
  cd "$work"
  ca65 -o clean-head-test.o clean-head-test.s
  ld65 -C clean-head-test.cfg -o clean-head-test clean-head-test.o
  sim65 -c -x 17000000 clean-head-test
)
printf '1541 cleaning routine restored the motor and phase and refused unsafe states\n'

ditto -c -k "$work/bin" "$work/bin.zip"
ditto -c -k "$work/lib" "$work/lib.zip"
ditto -c -k "$downloads" "$work/sources.zip"
