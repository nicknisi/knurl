#!/bin/sh
# Rebuild knurl.icns after editing the SVGs. Needs macOS and rsvg-convert (brew install librsvg).
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
set=$tmp/knurl.iconset
mkdir "$set"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        px=$((size * scale))
        src=icon.svg name=icon_${size}x${size}
        if [ "$px" -le 32 ]; then src=icon-small.svg; fi
        if [ "$scale" = 2 ]; then name=$name@2x; fi
        rsvg-convert -w "$px" -h "$px" "$src" -o "$set/$name.png"
    done
done
iconutil -c icns "$set" -o knurl.icns
