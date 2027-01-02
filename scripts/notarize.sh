#!/bin/bash
set -euo pipefail
app=dist/Knurl.app
dmg=dist/Knurl.dmg
[[ -d $app && ! -e $app.zip && ! -e $dmg ]] ||
    { echo "Build Knurl.app first and move any previous ZIP or DMG aside." >&2; exit 1; }
codesign --verify --deep --strict "$app"
authority=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -n 1)
[[ -n $authority ]] || { echo "Notarization needs a Developer ID Application signature." >&2; exit 1; }
identity=${KNURL_SIGN_IDENTITY:-$authority}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ditto -c -k --keepParent "$app" "$tmp/app.zip"
xcrun notarytool submit "$tmp/app.zip" --wait "$@"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$app.zip"
bash scripts/dmg.sh "$app" "$dmg"
codesign --force --sign "$identity" --timestamp "$dmg"
codesign --verify --strict "$dmg"
xcrun notarytool submit "$dmg" --wait "$@"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"
