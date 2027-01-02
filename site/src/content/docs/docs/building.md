---
title: Build from Source
description: Compile the Knurl daemon, native Blood GUI editor, virtual camera worker, macOS app bundle, DMG, and test suite.
---

Knurl is written in **Blood 0.0.28** with minimal platform native bindings in Objective-C/Swift (macOS) and C (Linux).

## Prerequisites

- [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28), Git, and Make.
- **macOS:** Apple Silicon, macOS 15+, and Xcode Command Line Tools.
- **Linux:** glibc, Clang 19+, libc development headers (`libc6-dev`), and Linux headers (`linux-libc-dev`). Python 3 is required for `make test`.

## Build targets

```sh
gh repo clone nicknisi/knurl
cd knurl

make daemon               # CLI + background manager only (no GUI deps)
make camera               # virtual camera worker (knurl-camera)
make gui                  # daemon + camera + native editor (gui/knurlgui)
make all                  # build daemon, gui, and camera together
```

Verify without hardware access:

```sh
./knurl check example.json
./knurl probe             # read-only Bluetooth MX Master 4 query
./knurl run               # start foreground manager (Ctrl+C to stop)
```

### Installing locally

```sh
make install              # installs knurl, knurl-gui, knurl-camera to ~/.local/bin
make install PREFIX=/usr/local
```

On Linux, build and install the optional StatusNotifierItem tray and `.desktop` launcher (requires `libayatana-appindicator3-dev` on Debian/Ubuntu or `libayatana-appindicator` on Arch):

```sh
make install-tray
```

### macOS app bundle and DMG

```sh
make app                  # builds dist/Knurl (local).app (unsigned; no camera extension activation)
make dmg                  # builds dist/Knurl.dmg from dist/Knurl.app
```

For signed builds capable of activating the Core Media I/O Camera Extension, see [Packaging & Releases](/docs/packaging/).

## Linux GUI renderer (`wgpu-native` v29)

Only `knurl-gui` needs graphics dependencies. On Debian 13, install:

```sh
sudo apt-get install clang make git libc6-dev linux-libc-dev \
  libwayland-dev libxcb1-dev libxkbcommon-dev libxkbcommon-x11-dev \
  libfreetype6-dev libharfbuzz-dev libfontconfig1-dev libvulkan-dev \
  fonts-dejavu-core mesa-vulkan-drivers
```

Then install **wgpu-native v29.0.1.1** headers into `/usr/local/include/webgpu/` and `libwgpu_native.so` into `/usr/local/lib/`, followed by `sudo ldconfig`:

```sh
case "$(uname -m)" in
  aarch64) digest=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a ;;
  x86_64)  digest=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a ;;
  *) echo "Check upstream for your architecture"; exit 1 ;;
esac
archive="wgpu-linux-$(uname -m)-release.zip"
gh release download v29.0.1.1 --repo gfx-rs/wgpu-native --pattern "$archive"
echo "$digest  $archive" | sha256sum -c -
unzip "$archive" 'include/*' 'lib/*.so' -d wgpu
sudo install -d /usr/local/include/webgpu /usr/local/lib
sudo install -m 644 wgpu/include/webgpu/*.h /usr/local/include/webgpu/
sudo install -m 755 wgpu/lib/libwgpu_native.so /usr/local/lib/
sudo ldconfig
```

Confirm `ldd gui/knurlgui` resolves `libwgpu_native.so`.

## Running the test suite

```sh
make test
```

`make test` builds all targets and runs:

- `blood check`, `blood lint`, and `blood test --release` across root, `gui/`, and `camera/`
- CLI config validation (`./knurl check example.json`)
- Isolated tests for login entries (`tests/login.sh`), Key Lights (`tests/lights.sh`), camera config (`tests/camera.sh`), desktop entry (`tests/desktop.py`), Developer ID signing matching (`tests/signing.py`), DMG packaging (`tests/dmg.sh`), and the hosted install script (`tests/install.sh`)
- Native C/Objective-C/Swift unit tests (voice reports, Fn/scroll physics, menu & in-app update verification, UVC, Core Image/Vision camera pipeline, CMIO frame bridge)
- Simulated HID++ 2.0 replay sessions (`tests/replay.sh`)

Tests never alter your personal config, login items, or physical devices.

## Rebuilding GUI artwork and icons

Device artwork and icons live as SVGs under `gui/assets/` and `brand/`. After editing any SVG:

```sh
python3 gui/assets/build.py   # requires Pillow and rsvg-convert; regenerates gui/assets.c
bash brand/build.sh           # macOS only; rebuilds brand/knurl.icns
```
