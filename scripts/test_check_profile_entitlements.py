"""Unit tests for scripts/check_profile_entitlements.py.

Run from the repo root:  python3 -m unittest discover -s scripts -p 'test_*.py'
"""

from __future__ import annotations

import contextlib
import io
import plistlib
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))

import check_profile_entitlements as cpe

ENTITLEMENTS = SCRIPTS.parent / "HomeData" / "HomeData.entitlements"
BUNDLE = "com.tollbooth.dpyc.HomeData"

#: What the live "HomeData Mac AppStore" profile granted on 2026-12-30.
MAC_GRANTS = {
    "application-identifier": f"JHPQNMW73Z.{BUNDLE}",
    "com.apple.application-identifier": f"JHPQNMW73Z.{BUNDLE}",
    "com.apple.developer.homekit": True,
    "com.apple.developer.icloud-container-identifiers": [],
    "com.apple.developer.icloud-services": "*",
    "com.apple.developer.team-identifier": "JHPQNMW73Z",
    "com.apple.developer.ubiquity-kvstore-identifier": "JHPQNMW73Z.*",
    "get-task-allow": False,
    "keychain-access-groups": ["JHPQNMW73Z.*", "com.apple.token"],
}


def enveloped(grants: dict) -> bytes:
    """A profile as Apple ships it: the plist wrapped in CMS bytes."""
    body = plistlib.dumps({"Name": "HomeData Mac AppStore", "UUID": "U",
                           "Platform": ["OSX"], "TeamIdentifier": ["JHPQNMW73Z"],
                           "Entitlements": grants})
    return b"\x30\x80\x06\x09" + body + b"\x00\x00\xa0\x82"


def run(grants: dict) -> tuple[int, str]:
    with tempfile.TemporaryDirectory() as tmp:
        profile = Path(tmp) / "mac.provisionprofile"
        profile.write_bytes(enveloped(grants))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = cpe.main(["--entitlements", str(ENTITLEMENTS),
                             "--bundle-id", BUNDLE, "--profile", str(profile)])
    return code, out.getvalue()


class CheckProfileEntitlementsTest(unittest.TestCase):
    def test_live_mac_profile_covers_the_app(self):
        code, out = run(MAC_GRANTS)
        self.assertEqual(code, 0, out)
        self.assertIn("covers every restricted entitlement", out)

    def test_missing_capability_fails(self):
        grants = {k: v for k, v in MAC_GRANTS.items()
                  if k != "com.apple.developer.ubiquity-kvstore-identifier"}
        code, out = run(grants)
        self.assertEqual(code, 1)
        self.assertIn("com.apple.developer.ubiquity-kvstore-identifier is not in the profile", out)

    def test_wrong_team_wildcard_fails(self):
        code, out = run({**MAC_GRANTS,
                         "com.apple.developer.ubiquity-kvstore-identifier": "OTHERTEAM.*"})
        self.assertEqual(code, 1)
        self.assertIn("is not granted by 'OTHERTEAM.*'", out)

    def test_sandbox_keys_are_never_required_of_the_profile(self):
        self.assertEqual(cpe.gaps({"com.apple.security.personal-information.location": True}, {}), [])

    def test_xcode_variables_expand_with_the_profile_team(self):
        self.assertEqual(
            cpe.expand("$(TeamIdentifierPrefix)$(CFBundleIdentifier)",
                       {"TeamIdentifierPrefix": "T.", "CFBundleIdentifier": BUNDLE}),
            f"T.{BUNDLE}")

    def test_array_entitlements_must_each_be_granted(self):
        granted = {"keychain-access-groups": ["JHPQNMW73Z.*"]}
        self.assertEqual(cpe.gaps({"keychain-access-groups": ["JHPQNMW73Z.a"]}, granted), [])
        self.assertEqual(len(cpe.gaps({"keychain-access-groups": ["X.a"]}, granted)), 1)


if __name__ == "__main__":
    unittest.main()
