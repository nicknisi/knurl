"""Run against the replay executable only, with no real profile or devices."""
import errno
import os
from pathlib import Path
import pty
import re
import select
import subprocess
import tempfile


def invoke(*args, success=True):
    p = subprocess.run(["./knurl", *args], env=env, stdin=subprocess.DEVNULL,
                       text=True, capture_output=True, timeout=5)
    assert p.returncode == (0 if success else 1), (args, p)
    if not success:
        assert not p.stdout and p.stderr.startswith("knurl: "), (args, p)
        return p.stderr
    assert not p.stderr and "\033" not in p.stdout, (args, p)
    return p.stdout


def terminal(**settings):
    master, slave = pty.openpty()
    try:
        p = subprocess.Popen(["./knurl", "--help"], env={**env, **settings}, stdout=slave)
    finally:
        os.close(slave)
    output = bytearray()
    try:
        while select.select([master], [], [], 5)[0]:
            try:
                chunk = os.read(master, 4096)
            except OSError as error:
                if error.errno == errno.EIO:
                    break
                raise
            if not chunk:
                break
            output.extend(chunk)
        assert p.wait(timeout=2) == 0
    finally:
        os.close(master)
        if p.poll() is None:
            p.kill()
            p.wait()
    return output.decode().replace("\r\n", "\n")


with tempfile.TemporaryDirectory() as home:
    env = dict(os.environ, HOME=home, XDG_CONFIG_HOME=home, TERM="xterm-256color")
    env.pop("NO_COLOR", None)
    overview = invoke()
    assert overview == invoke("-h") == invoke("--help") == invoke("help")
    assert invoke("-V") == invoke("--version")
    assert invoke("-V").split()[1] in overview
    assert "session" not in overview
    for name in "run desktop lights camera mic check login app monitor probe".split():
        page = invoke("help", name)
        assert f"Usage: knurl {name}" in page and name in overview
        assert page == invoke(name, "-h") == invoke(name, "--help") == invoke(name, "help")
    for name in ("lights", "camera"):
        assert invoke(name, "--config", "missing", "help") == invoke("help", name)
    assert invoke("lights", "toggle", "--help") == invoke("help", "lights")
    assert invoke("camera", "install", "-h") == invoke("help", "camera")
    assert invoke("login", "on", "-h") == invoke("help", "login")
    assert str(Path(home) / "knurl/config.json") in invoke("check", "--help")
    assert "knurl lights" in invoke("lihgts", success=False)
    assert "knurl camera" in invoke("help", "camra", success=False)
    assert "knurl camera list" in invoke("camera", "use", success=False)
    assert "knurl lights left brightness 60" in invoke("lights", "left", "brightness", "101", success=False)
    assert "2900" in invoke("lights", "temperature", success=False)
    assert "knurl login on" not in invoke("login", "of", success=False)
    assert "knurl desktop" in invoke("desktop", "install", success=False)
    assert "file path" in invoke("check", "--config", success=False)
    assert "\033" not in invoke("bad\033[2J", success=False)
    assert not list(Path(home).iterdir())
    plain = terminal(NO_COLOR="1")
    assert plain == overview == terminal(TERM="dumb")
    color = terminal()
    assert "\033[" in color and re.sub(r"\033\[[0-9;]+m", "", color) == overview
    subprocess.run(["./knurl", "check", "--config", "test.json"], env=env, check=True)
print("Help, terminal styling, config flags and safe error suggestions passed")
