#!/bin/bash
# Run without privileges or network in the Arch builder, using the tested tarball.
set -euo pipefail
version=$(<version.txt)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
out=$PWD/dist
src=$out/knurl-linux-x86_64.tar.gz
sha=$(sha256sum "$src" | cut -d' ' -f1)
cp "$src" "$work/knurl-$version.tar.gz"
awk -v version="$version" -v sha="$sha" '{gsub("@VERSION@",version);gsub("@SHA256@",sha);print}' \
    packaging/PKGBUILD.in > "$work/PKGBUILD"
cd "$work"
makepkg --printsrcinfo > SRCINFO
makepkg --nodeps --noconfirm
mkdir test
bsdtar xf ./*.pkg.tar.zst -C test
test/usr/bin/knurl check test/usr/share/knurl/example.json
test "$(test/usr/bin/knurl camera list)" = '[]'
test -x test/usr/lib/knurl/knurl-tray
test -f test/usr/share/icons/hicolor/scalable/apps/knurl.svg
cp ./*.pkg.tar.zst PKGBUILD SRCINFO "$out/"
