"""Exercise the real manager with a fake worker. Never open a device."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import tempfile
import time


def wait_for(expected):
    for _ in range(100):
        if log.exists() and log.read_text().splitlines() == expected:
            return
        time.sleep(.05)
    raise AssertionError((expected, log.read_text() if log.exists() else None))


glyph = re.search(r'd="([^"]+)"', Path("brand/menu.svg").read_text())[1]
assert glyph in re.sub(r'"\n\s*"', "", Path("camera/menu.m").read_text()), "Copy brand/menu.svg into camera/menu.m"

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    exe = shutil.copy2("knurl", root)
    env = dict(os.environ, TMPDIR=temp, HOME=temp, XDG_CONFIG_HOME=temp)
    worker = root / ("KnurlDesktop" if sys.platform == "darwin" else "knurl-camera")
    log = root / "log"
    cfg = root / "test config.json"
    cfg.write_text(json.dumps({"camera": {"sources": [{"id": "usb:test", "name": "Desk"}]}}))
    worker.write_text("""#!/usr/bin/env python3
import signal,sys
from pathlib import Path
def event(name):
    with open("log", "a") as f: print(name, file=f)
def stop(*args):
    event("stop")
    sys.exit(0)
assert Path(sys.argv[2]) == Path.cwd() / "test config.json"
signal.signal(signal.SIGTERM, stop)
event(sys.argv[1])
signal.pause()
""")
    worker.chmod(0o700)
    camera = [exe, "camera", "--config", cfg]
    proc = sp.Popen([exe, "session", cfg], cwd=root, env=env, stdout=sp.PIPE, text=True)
    try:
        assert proc.stdout.readline().strip() == "Camera: off"
        assert not log.exists()
        sp.run([*camera, "on"], env=env, check=True)
        wait_for(["desktop-camera"])
        assert sp.run([exe, "run", cfg], env=env, timeout=3).returncode != 0
        sp.run([*camera, "off"], env=env, check=True)
        wait_for(["desktop-camera", "stop"])
        sp.run([*camera, "on"], env=env, check=True)
        wait_for(["desktop-camera", "stop", "desktop-camera"])
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    assert proc.returncode == 0
    wait_for(["desktop-camera", "stop"] * 2)
    proc = sp.Popen([exe, "run", cfg], cwd=root, env=env)
    try:
        wait_for(["desktop-camera", "stop"] * 2 + ["managed"])
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    wait_for(["desktop-camera", "stop"] * 2 + ["managed", "stop"])
    print("Desktop camera opt-in, reload, single manager and shutdown passed")
