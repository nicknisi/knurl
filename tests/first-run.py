"""Run the replay binary with a real terminal and fake Bonjour/Avahi and HTTP."""
import json
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile

binary = str(Path("knurl").resolve())
scratch = tempfile.TemporaryDirectory()
os.chdir(scratch.name)
os.environ.update(PATH=f"{Path.cwd()}:{os.environ['PATH']}", XDG_CONFIG_HOME=str(Path.cwd() / "config"))
config = Path("config/knurl/config.json")
writes = Path("writes")
for name, script in {
    "avahi-browse": """
for side in left right; do
    echo "=;en0;IPv4;$side;_elg._tcp;local;$side.local;127.0.0.1;9123"
done""",
    "curl": """
case "$*" in
    *left.local*) name=left ;;
    *right.local*) name=right ;;
    *) exit 1 ;;
esac
case "$*" in
    *accessory-info)
        echo "$name" >> lookups
        echo "{\\"productName\\":\\"Elgato Key Light\\",\\"serialNumber\\":\\"$name\\",\\"features\\":[\\"lights\\"]}"
        exit ;;
    *PUT*) echo "$name" >> writes ;;
esac
echo '{"numberOfLights":1,"lights":[{"on":0,"brightness":50,"temperature":250}]}'""",
}.items():
    Path(name).write_text("#!/bin/sh\n" + script + "\n")
    Path(name).chmod(0o700)


def terminal(*args, answer=b"y\n", success=True, edit=None):
    master, slave = pty.openpty()
    try:
        with subprocess.Popen([binary, "lights", *args], stdin=slave, stdout=slave, stderr=slave) as p:
            out = b""
            try:
                if edit:
                    while b"Remember" not in out:
                        assert select.select([master], [], [], 5)[0], out
                        out += os.read(master, 8192)
                    edit()
                os.write(master, answer)
                code = p.wait(timeout=8)
            finally:
                p.kill()
            out = (out + os.read(master, 8192)).decode()
            assert (code == 0) == success, (args, out)
            return out
    finally:
        os.close(master)
        os.close(slave)


discover = subprocess.check_output([binary, "lights", "discover"])
assert set(json.loads(discover)) == {"left", "right"} and not config.exists()
pipe = subprocess.run([binary, "lights", "toggle"], input=b"yes\n", capture_output=True)
assert pipe.returncode != 0 and not config.exists() and not writes.exists()
preview = terminal(answer=b"n\n")
assert all(word in preview for word in ("left", "right", "OFF", "50%", "4000", "Remember"))
terminal("toggle", answer=b"n\n", success=False)
assert not writes.exists() and not config.exists()
assert "Remember" in terminal("toggle")
assert sorted(writes.read_text().splitlines()) == ["left", "right"]
assert config.stat().st_mode & 0o777 == 0o600
assert config.parent.stat().st_mode & 0o777 == 0o700
assert json.loads(config.read_bytes()) == {"lights": json.loads(discover)}
Path("lookups").write_text("")
assert "Remember" not in terminal("left", "on")
assert Path("lookups").read_text().splitlines() == ["left"]
assert writes.read_text().splitlines()[-1] == "left"
writes.unlink()
config.unlink()
legacy = '{"keys":{"voice":"fn"}}'
terminal("on", success=False, edit=lambda: config.write_text(legacy))
assert config.read_text() == legacy and not writes.exists()
terminal()
assert json.loads(config.read_text()) == {"au05": json.loads(legacy), "lights": json.loads(discover)}
config.unlink()
config.symlink_to("dotfile")
terminal("on", success=False)
assert config.is_symlink() and not config.exists()
target = config.resolve()
target.write_text("{oops")
terminal("on", success=False)
assert target.read_text() == "{oops" and not writes.exists()
profile = {"au05": {"keys": {"voice": "fn"}}, "mx4": {"dpi": 1600}, "lights": {}}
target.write_text(json.dumps(profile))
terminal("on", success=False, edit=lambda: target.write_text("{}"))
assert target.read_text() == "{}" and not writes.exists()
target.write_text(json.dumps(profile))
assert "Remember" in terminal(answer=b"\n")
profile["lights"] = json.loads(discover)
assert config.is_symlink() and json.loads(target.read_bytes()) == profile and not writes.exists()
print("First-run terminal, consent, private save and symlink tests passed")
