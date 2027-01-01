#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
root=$PWD
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
cp ./*.blood native/*.h tests/replay.c native/job.c "$d"
cd "$d"
printf '%s\n' 'Package {
    name: "knurl"
    entry: "knurl.main"
    toolchain: "0.0.28"
    ffi: Ffi { symbols: ["kn_*"], common: Link { c_sources: ["replay.c", "job.c"] } }
}' > package.blood
printf '%s\n' '{
  "au05": {"keys": {"voice": "fn", "enter": "enter"}},
  "mx4": {
    "keys": {"back":"none", "wheelup":"wheelup", "thumbright":"scrollright", "gestureleft":"esc"},
    "apps": {"test": {"back":"ctrl+c"}},
    "dpi":1600, "smartshift":50, "wheel_mode":"ratchet", "haptics":55,
    "invert_wheel":true, "hi_res":false, "invert_thumb":true
  }
}' > test.json
printf '#!/bin/sh\necho test\n' > active
chmod +x active
blood build --release --opt z
KNURL_APP="$d/active" ./knurl run test.json
python3 "$root/tests/cli.py"
python3 "$root/tests/first-run.py"
KNURL_REPLAY_SETUP=1 python3 "$root/tests/input-setup.py"
