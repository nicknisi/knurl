#!/bin/bash
# Verify scripts/dmg.sh produces a mountable DMG with Knurl.app and an Applications symlink.
set -euo pipefail
[[ $(uname -s) == Darwin ]] || exit 0
tmp=$(mktemp -d)
mnt=$tmp/mnt
cleanup() {
    if [[ -d $mnt ]] && mount | grep -Fq "on $mnt "; then
        hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT

app=$tmp/Knurl.app
mkdir -p "$app/Contents/MacOS"
printf '#!/bin/sh\necho ok\n' > "$app/Contents/MacOS/KnurlDesktop"
chmod 755 "$app/Contents/MacOS/KnurlDesktop"

dmg=$tmp/Knurl.dmg
bash scripts/dmg.sh "$app" "$dmg"
test -s "$dmg"

# Refuses to overwrite an existing DMG without explicit removal.
if bash scripts/dmg.sh "$app" "$dmg" 2>/dev/null; then
    echo "expected scripts/dmg.sh to refuse overwriting an existing DMG" >&2
    exit 1
fi

mkdir -p "$mnt"
hdiutil attach "$dmg" -nobrowse -readonly -mountpoint "$mnt" -quiet
test -x "$mnt/Knurl.app/Contents/MacOS/KnurlDesktop"
test "$(readlink "$mnt/Applications")" = "/Applications"
hdiutil detach "$mnt" -quiet
echo "DMG packaging test passed"
