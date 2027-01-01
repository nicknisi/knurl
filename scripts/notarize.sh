#!/bin/bash
set -euo pipefail
app=dist/Knurl.app
[[ -d $app && ! -e $app.zip ]] || { echo "Build Knurl.app first and move any previous ZIP aside." >&2; exit 1; }
codesign --verify --deep --strict "$app"
codesign -dvv "$app" 2>&1 | grep '^Authority=Developer ID Application:' >/dev/null ||
    { echo "Notarization needs a Developer ID Application signature." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ditto -c -k --keepParent "$app" "$tmp/app.zip"
xcrun notarytool submit "$tmp/app.zip" --wait "$@"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$app.zip"
