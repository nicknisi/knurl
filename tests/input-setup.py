"""Terminal setup against replay.c only. Never start a real HID manager."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

assert os.environ["KNURL_REPLAY_SETUP"] == "1"
binary = str(Path("knurl").resolve())
scratch = tempfile.TemporaryDirectory()
os.chdir(scratch.name)
os.environ["XDG_CONFIG_HOME"] = str(Path.cwd() / "config")
config = Path("config/knurl/config.json")


@contextmanager
def run():
    master, slave = pty.openpty()
    with subprocess.Popen([binary, "run"], stdin=slave, stdout=slave, stderr=slave) as p:
        pending = b""

        def expect(text):
            nonlocal pending
            deadline = time.monotonic() + 5
            while text.encode() not in pending:
                assert p.poll() is None and select.select([master], [], [], max(0, deadline - time.monotonic()))[0], (text, pending)
                pending += os.read(master, 8192)
            before, pending = pending.split(text.encode(), 1)
            return before

        try:
            expect("Knurl listening")
            yield expect, lambda answer: os.write(master, answer + b"\n")
            p.terminate()
            assert p.wait(timeout=4) == 0
        finally:
            p.kill()
            os.close(master)
            os.close(slave)


au, mx = Path("plug-au05"), Path("plug-mx4")
with run() as (expect, answer):
    assert not config.exists()
    au.touch()
    expect("AU05 detected")
    assert not config.exists()
    answer(b"y")
    expect("AU05 connected")
    assert json.loads(config.read_text())["au05"]["keys"]["voice"] == "fn"
    assert config.stat().st_mode & 0o777 == 0o600
    mx.touch()
    expect("MX Master 4 detected")
    # Key releases on the existing keypad must continue through the other prompt.
    Path("press").touch()
    expect("Fn released")
    answer(b"yes")
    expect("MX Master 4 connected")
    saved = json.loads(config.read_text())
    assert set(saved) == {"au05", "mx4"}
    assert set(saved["mx4"]) == {"keys"} and set(saved["mx4"]["keys"]) == {"back", "forward"}

with run() as (expect, _):
    assert b"detected" not in expect("MX Master 4 connected")
    assert json.loads(config.read_text()) == saved

mx.unlink()
config.unlink()
config.symlink_to("dotfile")
profile = {"lights": {"desk": {"host": "desk.local", "serial": "TEST"}}}
config.write_text(json.dumps(profile))
with run() as (expect, answer):
    expect("AU05 detected")
    answer(b"n")
    expect("Skipped")
    assert json.loads(config.read_text()) == profile
with run() as (expect, answer):
    expect("AU05 detected")
    answer(b"y")
    expect("AU05 connected")
    assert config.is_symlink()
    assert json.loads(config.read_text()) == dict(profile, au05=saved["au05"])

config.write_text("{broken")
assert subprocess.run([binary, "run"], stdin=subprocess.DEVNULL, timeout=3).returncode != 0
assert config.read_text() == "{broken"
config.unlink()
au.unlink()
with run() as (expect, _):
    config.write_text(json.dumps({"au05": saved["au05"]}))
    expect("Knurl listening")
    au.touch()
    assert b"detected" not in expect("AU05 connected")
    config.write_text("{broken")
    expect("keeping previous settings")
    Path("press").touch()
    expect("Fn released")
    replacement = config.with_suffix(".new")
    replacement.write_text(json.dumps({"au05": saved["au05"]}))
    replacement.replace(config)
    expect("Knurl listening")
    expect("AU05 connected")
assert json.loads(config.read_text()) == {"au05": saved["au05"]}
print("Input setup, late arrivals, parallel key releases and restart passed")
