#!/bin/bash
# Build a compressed drag-to-Applications DMG from a built Knurl.app bundle.
set -euo pipefail
app=${1:-dist/Knurl.app}
dmg=${2:-dist/Knurl.dmg}
[[ -d $app ]] || { echo "App bundle not found: $app" >&2; exit 1; }
[[ ! -e $dmg ]] || { echo "Move any previous DMG aside before rebuilding: $dmg" >&2; exit 1; }
mkdir -p "$(dirname "$dmg")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stage=$tmp/Knurl
mkdir -p "$stage"
# ditto preserves code signatures, symlinks and extended attributes inside the bundle.
ditto "$app" "$stage/Knurl.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Knurl" -srcfolder "$stage" -fs HFS+ -format UDZO \
    -imagekey zlib-level=9 "$tmp/Knurl.dmg" >/dev/null
mv "$tmp/Knurl.dmg" "$dmg"
