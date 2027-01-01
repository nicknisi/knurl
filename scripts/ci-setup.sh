#!/bin/sh
# Run on the macOS runner or inside the disposable Debian CI container.
set -eu
prefix=${1:?supply the directory for the Blood compiler}
version=0.0.28
case "$(uname -s)/$(uname -m)" in
    Darwin/arm64)
        target=macos-arm64
        digest=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
        ;;
    Linux/aarch64)
        target=linux-arm64
        digest=657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce
        wgpu=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a
        ;;
    Linux/x86_64)
        target=linux-x86_64
        digest=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b
        wgpu=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a
        ;;
    *) echo "Unsupported build host" >&2; exit 1 ;;
esac

if [ -n "${wgpu:-}" ]; then
    test -f /.dockerenv || { echo "Use a disposable Debian container on Linux" >&2; exit 1; }
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y --no-install-recommends clang make git ca-certificates curl unzip python3 \
        libdigest-sha-perl libc6-dev linux-libc-dev pkg-config libwayland-dev libxcb1-dev \
        libxkbcommon-dev libxkbcommon-x11-dev libfreetype6-dev libharfbuzz-dev \
        libfontconfig1-dev libvulkan-dev mesa-vulkan-drivers fonts-dejavu-core \
        xauth xvfb patchelf desktop-file-utils jq libayatana-appindicator3-dev dbus-daemon libglib2.0-bin
fi

fetch() {
    curl -fsSL --retry 3 --max-time 180 "$1" -o "$2"
    printf '%s  %s\n' "$3" "$2" | shasum -a 256 -c -
}
mkdir -p "$prefix"
cd "$prefix"
fetch "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-$target.tar.gz" blood.tgz "$digest"
tar xzf blood.tgz
./blood --version

if [ -n "${wgpu:-}" ]; then
    fetch "https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-$(uname -m)-release.zip" wgpu.zip "$wgpu"
    unzip -qo wgpu.zip 'include/*' 'lib/*.so'
    install -d /usr/local/include/webgpu /usr/local/lib
    install -m 644 include/webgpu/*.h /usr/local/include/webgpu/
    install -m 755 lib/libwgpu_native.so /usr/local/lib/
    ldconfig
    fetch 'https://raw.githubusercontent.com/gfx-rs/wgpu-native/6aed50955d934ac36049ba8d002034841633ae02/LICENSE.MIT' \
        LICENSE.wgpu-native c7fea58d1cfe49634cd92e54fc10a9d871f4b275321a4cd8c09e449122caaeb4
fi
