"""Find Knurl's Developer ID signing materials without exporting a private key."""
import argparse
import datetime
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HOST = "com.github.nicknisi.knurl.camera"
EXTENSION = HOST + ".extension"


def select_identity(output, team_id=None, wanted=None):
    found = re.findall(r'([A-Fa-f0-9]{40}) "(Developer ID Application: .+ \(([A-Z0-9]{10})\))"', output)
    # The same certificate can appear in both login and System keychains.
    matches = list(dict.fromkeys(
        (cert.upper(), team) for cert, name, team in found
        if (not team_id or team == team_id)
        and (not wanted or wanted in (name, cert) or wanted.upper() == cert.upper())
    ))
    if not matches:
        raise SystemExit("No matching Developer ID Application identity with a private key. "
                         "Run this on the signing Mac with its login keychain unlocked.")
    if len(matches) != 1:
        raise SystemExit("Multiple identities found. Set KNURL_TEAM_ID or KNURL_SIGN_IDENTITY to select one.")
    return matches[0]


def identity():
    output = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    return select_identity(output, os.getenv("KNURL_TEAM_ID"), os.getenv("KNURL_SIGN_IDENTITY"))


def matches_profile(profile, identifier, team, cert):
    entitlements = profile.get("Entitlements", {})
    # security find-identity identifies certificates by their SHA-1 fingerprint.
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    return (profile.get("ExpirationDate", datetime.datetime.min) > now
            and profile.get("ProvisionsAllDevices") is True
            and entitlements.get("com.apple.application-identifier") == team + "." + identifier
            and (identifier != HOST or entitlements.get("com.apple.developer.system-extension.install") is True)
            and any(hashlib.sha1(data).hexdigest() == cert.lower() for data in profile.get("DeveloperCertificates", [])))


def signing_env():
    cert, team = identity()
    env = dict(os.environ, KNURL_TEAM_ID=team, KNURL_SIGN_IDENTITY=cert)
    library = Path.home() / "Library"
    folders = [library / folder / "Provisioning Profiles" for folder in ("Developer/Xcode/UserData", "MobileDevice")]
    candidates = [p for folder in folders for p in folder.glob("*.provisionprofile")]
    missing = []
    for var, identifier in [("KNURL_APP_PROFILE", HOST), ("KNURL_EXTENSION_PROFILE", EXTENSION)]:
        paths = [Path(env[var]).expanduser()] if env.get(var) else candidates
        valid = []
        for path in paths:
            result = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True)
            if result.returncode:
                continue
            profile = plistlib.loads(result.stdout)
            if matches_profile(profile, identifier, team, cert):
                valid.append((profile["ExpirationDate"], path))
        if valid:
            env[var] = str(max(valid)[1].resolve())
        else:
            missing.append(f"Missing valid Developer ID profile for {identifier}. Install it or set {var}.")
    if missing:
        raise SystemExit("\n".join(missing))
    return env


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check local credentials only")
    args = parser.parse_args()
    os.chdir(ROOT)
    env = signing_env()
    print("Developer ID Application and both Knurl provisioning profiles match.")
    if args.check:
        return
    if (ROOT / "dist/Knurl.app").exists():
        raise SystemExit("Move the previous dist/Knurl.app before signing a new build.")
    with tempfile.TemporaryDirectory() as tools:
        if not shutil.which("blood"):
            subprocess.run(["sh", "scripts/ci-setup.sh", tools], check=True)
            env["PATH"] = tools + os.pathsep + env["PATH"]
        subprocess.run(["make", "app"], env=env, check=True)


if __name__ == "__main__":
    main()
