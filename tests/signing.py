"""No real credentials, keychain access, signing or notary submissions."""
import datetime
import hashlib
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "camera/macos"))
from sign import EXTENSION, HOST, matches_profile, select_identity

key = b"fixture"
cert = hashlib.sha1(key).hexdigest().upper()
entitlements = {"com.apple.application-identifier": "TEST." + HOST,
                "com.apple.developer.system-extension.install": True}
profile = dict(DeveloperCertificates=[key], ProvisionsAllDevices=True,
               ExpirationDate=datetime.datetime.max, Entitlements=entitlements)
assert matches_profile(profile, HOST, "TEST", cert)
assert not matches_profile(profile, EXTENSION, "TEST", cert)
assert not matches_profile(profile, HOST, "TEST", "0" * 40)
assert not matches_profile(profile, HOST, "OTHER", cert)
assert not matches_profile(dict(profile, ExpirationDate=datetime.datetime.min), HOST, "TEST", cert)
assert not matches_profile(dict(profile, ProvisionsAllDevices=False), HOST, "TEST", cert)
del entitlements["com.apple.developer.system-extension.install"]
assert not matches_profile(profile, HOST, "TEST", cert)
entitlements["com.apple.application-identifier"] = "TEST." + EXTENSION
assert matches_profile(profile, EXTENSION, "TEST", cert)
line = f'  1) {cert} "Developer ID Application: Example (ABCDE12345)"\n'
other = f'  2) {"A" * 40} "Developer ID Application: Other (FGHIJ67890)"\n'
assert select_identity(line + line) == (cert, "ABCDE12345")
assert select_identity(line + other, wanted=cert.lower()) == (cert, "ABCDE12345")
try:
    select_identity(line + other)
    assert False, "expected multiple identities to fail"
except SystemExit:
    pass
print("Developer ID profile checks passed")
