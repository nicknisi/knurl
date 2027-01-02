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

# Control legacy config without framing fields still passes knurl check.
python3 - <<'PY'
import json
from pathlib import Path
Path("legacy-no-framing.json").write_text(json.dumps({
    "camera": {
        "enabled": True,
        "sources": [{"id": "usb:desk", "name": "Desk"}],
        "cameras": {"usb:desk": {"uvc": {"zoom": 150}}}
    }
}))
PY
./knurl check legacy-no-framing.json

# Default and per-scene framing validate cleanly and survive CLI scene/overlay/background edits.
python3 - <<'PY'
import json
from pathlib import Path
Path("framing.json").write_text(json.dumps({
    "camera": {
        "enabled": True,
        "fallback_builtin": True,
        "sources": [{"id": "usb:desk", "name": "Desk"}],
        "framing": {"mode": "auto", "zoom": 1.3, "pan_x": 0.1, "pan_y": -0.1},
        "overlays": {"logo": {"path": "~/logo.svg"}},
        "scenes": {
            "follow_sc": {"framing": {"mode": "follow", "follow_zoom": 1.8}},
            "manual_sc": {"framing": {"mode": "manual", "zoom": 1.6, "pan_x": -0.25, "pan_y": 0.2}},
            "inherit_sc": {}
        },
        "active_scene": "follow_sc"
    }
}))
PY
./knurl check framing.json
./knurl camera --config framing.json scene inherit_sc
./knurl camera --config framing.json overlay toggle logo
./knurl camera --config framing.json background blur
python3 - <<'PY'
import json
from pathlib import Path
cam = json.loads(Path("framing.json").read_text())["camera"]
assert cam["framing"] == {"mode": "auto", "zoom": 1.3, "pan_x": 0.1, "pan_y": -0.1}
assert cam["scenes"]["follow_sc"]["framing"] == {"mode": "follow", "follow_zoom": 1.8}
assert cam["scenes"]["manual_sc"]["framing"] == {"mode": "manual", "zoom": 1.6, "pan_x": -0.25, "pan_y": 0.2}
assert "framing" not in cam["scenes"]["inherit_sc"]
PY
./knurl check framing.json

# Invalid framing configs and unknown fields under deny_unknown_fields must be rejected.
python3 - <<'PY'
import json
from pathlib import Path
bad_cases = [
    ("bad-mode.json", {"camera": {"framing": {"mode": "tracking"}}}),
    ("bad-zoom.json", {"camera": {"framing": {"mode": "manual", "zoom": 4.5}}}),
    ("bad-fzoom.json", {"camera": {"framing": {"mode": "follow", "follow_zoom": 0.5}}}),
    ("bad-pan.json", {"camera": {"framing": {"mode": "manual", "pan_x": 1.5}}}),
    ("bad-unknown.json", {"camera": {"framing": {"mode": "manual", "bogus": 1}}}),
    ("bad-scene-fr.json", {"camera": {"scenes": {"desk": {"framing": {"mode": "manual", "pan_y": -1.2}}}}}),
]
for name, payload in bad_cases:
    Path(name).write_text(json.dumps(payload))
PY
for f in bad-mode.json bad-zoom.json bad-fzoom.json bad-pan.json bad-unknown.json bad-scene-fr.json; do
    if ./knurl check "$f" >/dev/null 2>&1; then
        echo "Expected knurl check to reject $f" >&2
        exit 1
    fi
done
echo "Camera selection, fallback, failback, scenes, overlays, idle and persistence passed"
