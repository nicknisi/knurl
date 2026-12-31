#!/bin/sh
# No network or hardware: substitute the HTTP transport, not the controller.
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
export PATH="$d:$PATH" FIXTURE="$d"
printf '%s\n' '{"lights":{"left":{"host":"first.local","serial":"AAA"},"right":{"host":"second.local","serial":"BBB"}}}' > "$d/config.json"
printf '%s\n' '#!/bin/sh
set -eu
case "$*" in
  *first.local*) panel=AAA ;;
  *second.local*) panel=BBB ;;
  *) exit 2 ;;
esac
case "$*" in
  *accessory-info)
    if [ "$panel" = BBB ]; then
        case "${FAILURE:-}" in
            absent) exit 7 ;;
            replaced) panel=CCC ;;
        esac
    fi
    echo "{\"productName\":\"Elgato Key Light\",\"features\":[\"lights\"],\"serialNumber\":\"$panel\"}"
    ;;
  *elgato/lights)
    case "$*" in *PUT*) echo "$*" >> "$FIXTURE/$panel" ;; esac
    echo "{\"numberOfLights\":1,\"lights\":[{\"on\":0,\"brightness\":50,\"temperature\":250}]}"
    ;;
  *) exit 2 ;;
esac' > "$d/curl"
chmod +x "$d/curl"
lights() { ./knurl lights --config "$d/config.json" "$@"; }
./knurl lights --help > "$d/help"
grep -q 'knurl lights toggle' "$d/help"
grep -q '2900' "$d/help"
lights > "$d/status"
grep -q '"kelvin":4000' "$d/status"
lights status > "$d/status"
grep -q '"status":"ok"' "$d/status"
if lights brightness 101 2>"$d/error"; then exit 1; fi
grep -q 'brightness' "$d/error"
lights all status > "$d/status"
grep -q '"kelvin":4000' "$d/status"
test ! -e "$d/AAA" && test ! -e "$d/BBB"
lights left brightness 67 >/dev/null
grep -q '"brightness":67' "$d/AAA"
test ! -e "$d/BBB"
export FAILURE=replaced
if lights all off > "$d/status"; then exit 1; fi
grep -q 'different light' "$d/status"
grep -q '"on":0' "$d/AAA"
test ! -e "$d/BBB"
export FAILURE=absent
clang -Wall -Wextra -Werror tests/job.c -o "$d/job"
"$d/job" "$PWD/knurl" "$d/config.json" > "$d/result"
grep -q '"status":"offline"' "$d/result"
grep -q '"status":"ok"' "$d/result"
if lights all temperature 5000 > "$d/status"; then exit 1; fi
grep -q 'offline' "$d/status"
grep -q '"temperature":200' "$d/AAA"
test ! -e "$d/BBB"
unset FAILURE
lights all toggle >/dev/null
grep -q '"on":1' "$d/AAA"
grep -q '"on":1' "$d/BBB"
test "$(wc -l < "$d/BBB" | tr -d ' ')" = 1
lights toggle >/dev/null
lights on >/dev/null
lights off >/dev/null
lights brightness 42 >/dev/null
lights temperature 5000 >/dev/null
for panel in AAA BBB; do
    grep -q '"brightness":42' "$d/$panel"
    grep -q '"temperature":200' "$d/$panel"
    grep -q '"on":0' "$d/$panel"
done
test "$(wc -l < "$d/BBB" | tr -d ' ')" = 6
echo "Light control and identity tests passed"
