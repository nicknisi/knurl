#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
cp knurl tests/camera.c camera/main.blood camera/camera_profile.blood "$d"
cd "$d"
printf '%s\n' 'Package {
    name: "knurlcam"
    entry: "knurlcam.main"
    toolchain: "0.0.28"
    ffi: Ffi { symbols: ["kn_cam_*"], common: Link { c_sources: ["camera.c"] } }
}' > package.blood
blood build --release --opt z -o knurl-camera
export XDG_CONFIG_HOME="$d/config"
cfg=$XDG_CONFIG_HOME/knurl/config.json
./knurl camera list > inventory
grep -q 'usb:desk' inventory
if grep -q 'usb:duplicate' inventory; then exit 1; fi
test ! -e "$cfg"
./knurl camera use Desk mac:built-in
./knurl check
./knurl camera on
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["camera"]["enabled"] is True' "$cfg"
./knurl camera off
cp "$cfg" saved
if ./knurl camera use Other Missing; then exit 1; fi
if ./knurl camera use Desk usb:desk; then exit 1; fi
cmp saved "$cfg"
python3 - "$cfg" <<'PY'
import json, sys
from pathlib import Path
profile = json.loads(Path(sys.argv[1]).read_text())
profile["au05"] = {"keys": {"voice": "fn"}}
Path("during-call").write_text(json.dumps(profile))
PY
cp during-call cleared
./knurl camera --config cleared clear
./knurl-camera run during-call
printf '%s\n' '{"au05":{"keys":{"voice":"fn"}}}' > profile
ln -s profile link
./knurl camera --config link use Laptop
./knurl camera --config link clear
test -L link
python3 - <<'PY'
import json
from pathlib import Path
assert json.loads(Path("profile").read_text()) == {
    "au05": {"keys": {"voice": "fn"}}, "camera": {"sources": [], "enabled": False}
}
PY
./knurl check link

# Exercise V1 scenes, overlays, background, fallback_builtin, and camera: action bindings end-to-end.
python3 - <<'PY'
import json
from pathlib import Path
Path("v1.json").write_text(json.dumps({
    "au05": {"keys": {
        "voice": "camera:scene:next",
        "enter": "camera:overlay:logo:toggle",
        "ctrl+c": "camera:background:toggle"
    }},
    "camera": {
        "enabled": True,
        "fallback_builtin": True,
        "sources": [{"id": "usb:desk", "name": "Desk"}],
        "overlays": {
            "logo": {"path": "~/logo.svg", "opacity": 0.9},
            "lower": {"path": "~/lower.png"}
        },
        "scenes": {
            "main": {"camera": "usb:desk", "overlays": ["logo"], "background": {"mode": "blur", "strength": 14}},
            "clean": {"overlays": [], "background": {"mode": "none"}}
        },
        "active_scene": "main"
    }
}))
PY
./knurl check v1.json
./knurl camera --config v1.json scene next
./knurl camera --config v1.json overlay toggle logo
./knurl camera --config v1.json background toggle
./knurl camera --config v1.json fallback off
python3 - <<'PY'
import json
from pathlib import Path
cam = json.loads(Path("v1.json").read_text())["camera"]
assert cam["active_scene"] == "clean"
assert cam["scenes"]["clean"]["overlays"] == ["logo"]
assert cam["scenes"]["clean"]["background"]["mode"] == "blur"
assert "fallback_builtin" not in cam
PY
./knurl check v1.json
echo "Camera selection, fallback, failback, scenes, overlays, idle and persistence passed"
