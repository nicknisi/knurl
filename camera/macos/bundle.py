"""Package the Blood video host and its Core Media I/O system extension."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
version = (root / "version.txt").read_text().strip()
host_id = "com.github.nicknisi.knurl.camera"
extension_id = host_id + ".extension"
team = os.getenv("KNURL_TEAM_ID", "")
identity = os.getenv("KNURL_SIGN_IDENTITY", "")
profiles = {host_id: os.getenv("KNURL_APP_PROFILE"), extension_id: os.getenv("KNURL_EXTENSION_PROFILE")}
if any((identity, team, *profiles.values())) and not all((identity, team, *profiles.values())):
    raise SystemExit("Signing needs KNURL_TEAM_ID, KNURL_SIGN_IDENTITY, KNURL_APP_PROFILE and KNURL_EXTENSION_PROFILE")
group = (team or "UNSIGNED00") + "." + host_id


def metadata(bundle, identifier, executable):
    extension = identifier == extension_id
    info = dict(CFBundleName="Knurl Camera", CFBundleExecutable=executable, CFBundleIdentifier=identifier,
                CFBundlePackageType="SYSX" if extension else "APPL",
                CFBundleShortVersionString=version, CFBundleVersion=os.getenv("KNURL_BUILD", version),
                LSMinimumSystemVersion="15.0", NSSystemExtensionUsageDescription=
                "Keep Knurl Camera available while physical cameras connect and disconnect.")
    if extension:
        info["CMIOExtension"] = {"CMIOExtensionMachServiceName": group + ".extension"}
    else:
        info["LSUIElement"] = True
        info["NSCameraUsageDescription"] = "Send video from your chosen cameras to Knurl Camera during calls."
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    if not identity:
        return
    profile = profiles[identifier]
    decoded = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
    app_id = team + "." + identifier
    if decoded["Entitlements"].get("com.apple.application-identifier") != app_id:
        raise SystemExit(f"Provisioning profile does not match {app_id}")
    shutil.copyfile(profile, bundle / "Contents/embedded.provisionprofile")
    entitlements = {
        "com.apple.application-identifier": app_id,
        "com.apple.developer.team-identifier": team,
        "com.apple.security.application-groups": [group],
    }
    if extension:
        entitlements["com.apple.security.app-sandbox"] = True
    else:
        entitlements["com.apple.developer.system-extension.install"] = True
        entitlements["com.apple.security.device.camera"] = True
    entitlement_file = Path(tmp) / (identifier + ".entitlements")
    entitlement_file.write_bytes(plistlib.dumps(entitlements))
    subprocess.run(["codesign", "--force", "--options", "runtime", "--sign", identity,
                    "--entitlements", entitlement_file, bundle], check=True)
    subprocess.run(["codesign", "--verify", "--strict", bundle], check=True)


dist = root / "dist"
dist.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=dist) as tmp:
    app = Path(tmp) / "Knurl Camera.app"
    system = app / "Contents/Library/SystemExtensions" / (extension_id + ".systemextension")
    for bundle in (app, system):
        (bundle / "Contents/MacOS").mkdir(parents=True)
    shutil.copy2(root / "knurl-camera", app / "Contents/MacOS/KnurlCamera")
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
                    "-target", "arm64-apple-macosx15.0", "-O", root / "camera/macos/Extension.swift",
                    "-o", system / "Contents/MacOS/KnurlCameraExtension"], check=True)
    metadata(system, extension_id, "KnurlCameraExtension")
    metadata(app, host_id, "KnurlCamera")
    output = dist / ("Knurl Camera.app" if identity else "Knurl Camera (build check).app")
    if output.exists():
        if identity:
            raise SystemExit(f"Move the previous signed build before replacing {output}")
        shutil.rmtree(output)
    app.rename(output)
    print(output if identity else f"Ad-hoc build only, not installable: {output}")
