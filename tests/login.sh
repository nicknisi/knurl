#!/bin/sh
# Exercise only a disposable HOME. Never load a job in the real login session.
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
export HOME="$d/test & home" XDG_CONFIG_HOME="$d/test & home/config"
mkdir -p "$XDG_CONFIG_HOME/knurl"
cp example.json "$XDG_CONFIG_HOME/knurl/config.json"
cp "${1:-./knurl}" "$HOME/knurl"
kn() { "$HOME/knurl" login "$@"; }
kn status 2>&1 | grep '^off:'
kn on
kn status 2>&1 | grep '^on:'
if [ "$(uname)" = Darwin ]; then
    entry="$HOME/Library/LaunchAgents/com.github.nicknisi.knurl.plist"
    plutil -lint "$entry"
    test "$(plutil -extract ProgramArguments.1 raw "$entry")" = run
    test "$(plutil -extract ProgramArguments.2 raw "$entry")" = "$XDG_CONFIG_HOME/knurl/config.json"
else
    entry="$XDG_CONFIG_HOME/autostart/knurl.desktop"
    grep -F "Exec=\"$HOME/knurl\" run \"$XDG_CONFIG_HOME/knurl/config.json\"" "$entry"
    if command -v desktop-file-validate >/dev/null; then desktop-file-validate "$entry"; fi
fi
kn desktop
grep -q 'desktop' "$entry"
if [ "$(uname)" = Darwin ]; then
    test "$(plutil -extract ProgramArguments.1 raw "$entry")" = desktop
else
    grep -F "Exec=\"$HOME/knurl\" desktop \"$XDG_CONFIG_HOME/knurl/config.json\"" "$entry"
fi
kn off
test ! -e "$entry"
printf 'unrelated\n' > "$entry"
if kn off || kn on; then exit 1; fi
grep -q '^unrelated$' "$entry"
echo "Login test passed"
