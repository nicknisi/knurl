#!/bin/sh
set -eu
stage=$1 root=$2 version=$3
arch=$(dpkg --print-architecture)
case "$arch" in amd64|arm64) ;; *) exit 1 ;; esac
mkdir -p "$root/DEBIAN" "$root/usr/lib/knurl" "$root/usr/bin"
cp -R "$stage/lib" "$stage"/knurl "$stage"/knurl-* "$root/usr/lib/knurl/"
for tool in knurl knurl-gui; do ln -s "../lib/knurl/$tool" "$root/usr/bin/$tool"; done
install -Dm644 "$stage/knurl.desktop" "$root/usr/share/applications/knurl.desktop"
install -Dm644 "$stage/knurl.svg" "$root/usr/share/icons/hicolor/scalable/apps/knurl.svg"
install -Dm644 "$stage/camera/README.md" "$root/usr/share/doc/knurl/camera/README.md"
install -Dm644 "$stage/example.json" "$root/usr/share/knurl/example.json"
cp "$stage/README.md" "$root/usr/share/doc/knurl/"
printf '%s\n' "Package: knurl
Version: $version
Architecture: $arch
Maintainer: Knurl <nicknisi@users.noreply.github.com>
Homepage: https://github.com/nicknisi/knurl
Section: utils
Priority: optional
Depends: libc6 (>= 2.36)
Recommends: libwayland-client0, libxkbcommon0, libxcb1, libharfbuzz0b, libfontconfig1, libfreetype6, libvulkan1, libayatana-appindicator3-1
Suggests: curl, avahi-utils, libnss-mdns, xdotool, pulseaudio-utils, v4l2loopback-dkms
Description: Manage Knurl peripherals, lights and virtual cameras
 Desktop tools are optional. The editor requires glibc 2.38 or newer." > "$root/DEBIAN/control"
out="dist/knurl_${version}_${arch}.deb"
dpkg-deb --build --root-owner-group "$root" "$out"
dpkg-deb --extract "$out" "$root/test"
"$root/test/usr/bin/knurl" check "$root/test/usr/share/knurl/example.json"
"$root/test/usr/bin/knurl" camera list | jq -e 'type == "array"' >/dev/null
test -x "$root/test/usr/lib/knurl/knurl-tray"
test -f "$root/test/usr/share/icons/hicolor/scalable/apps/knurl.svg"
