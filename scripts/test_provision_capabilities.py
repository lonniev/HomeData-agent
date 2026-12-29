"""Unit tests for scripts/provision_capabilities.py.

Run from the repo root:  python3 -m unittest discover -s scripts -p 'test_*.py'

The App Store Connect API is replaced by an in-memory fake, so these tests
need no network, no secrets, and no third-party packages. Ported from
tollbooth-pricing-studio's scripts/test_provision_capabilities.py.
"""

from __future__ import annotations

import contextlib
import io
import sys
import types
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))

# asc_common imports PyJWT, which the provisioning workflow installs but a
# plain checkout may not have. The tests never sign a token.
try:
    import jwt  # noqa: F401
except ImportError:
    sys.modules["jwt"] = types.ModuleType("jwt")

import provision_capabilities as pc

BUNDLE = "com.tollbooth.dpyc.HomeData"
RESOURCE = "BUNDLE1"
ENTITLEMENTS = SCRIPTS.parent / "HomeData" / "HomeData.entitlements"
IOS = ("HomeData AppStore", "IOS_APP_STORE")
MAC = ("HomeData Mac AppStore", "MAC_CATALYST_APP_STORE")


class FakeASC:
    """Just enough of the App Store Connect API for the provisioning script."""

    def __init__(self, capabilities, profiles=()):
        self.capabilities = list(capabilities)
        self.profiles = [dict(p) for p in profiles]
        self.calls = []
        self.capability_bodies = []
        self.created = 0

    def api(self, method, path, token, body=None, query=None):
        self.calls.append((method, path))
        if method == "GET" and path == "/v1/bundleIds":
            return 200, {"data": [{"id": RESOURCE, "attributes": {"identifier": BUNDLE}}]}
        if method == "GET" and path == f"/v1/bundleIds/{RESOURCE}/bundleIdCapabilities":
            if "limit" in (query or {}):
                # The real API rejects paging on this relationship (HTTP 400).
                return 400, {"errors": [{"status": "400", "detail":
                    "The parameter 'limit' can not be used with this request"}]}
            return 200, {"data": [
                {"id": f"CAP{i}", "attributes": {"capabilityType": c}}
                for i, c in enumerate(self.capabilities)
            ]}
        if method == "GET" and path == f"/v1/bundleIds/{RESOURCE}/profiles":
            return 200, {"data": self.profiles}
        if method == "POST" and path == "/v1/bundleIdCapabilities":
            attributes = body["data"]["attributes"]
            self.capability_bodies.append(attributes)
            self.capabilities.append(attributes["capabilityType"])
            return 201, {"data": {"id": "CAPNEW"}}
        if method == "GET" and path == "/v1/certificates":
            return 200, {"data": [{"id": "CERT1", "attributes": {
                "expirationDate": "2099-01-01T00:00:00.000+00:00"}}]}
        if method == "GET" and path == "/v1/profiles":
            name = query["filter[name]"]
            return 200, {"data": [p for p in self.profiles if p["attributes"]["name"] == name]}
        if method == "DELETE" and path.startswith("/v1/profiles/"):
            pid = path.rsplit("/", 1)[1]
            self.profiles = [p for p in self.profiles if p["id"] != pid]
            return 204, {}
        if method == "POST" and path == "/v1/profiles":
            self.created += 1
            attrs = dict(body["data"]["attributes"], profileState="ACTIVE")
            pid = f"NEW{self.created}"
            self.profiles.append({"id": pid, "attributes": attrs})
            return 201, {"data": {"id": pid, "attributes": attrs}}
        raise AssertionError(f"unexpected call {method} {path}")

    def capability_writes(self):
        return [c for c in self.calls if c == ("POST", "/v1/bundleIdCapabilities")]

    def active_profiles(self):
        return {p["attributes"]["name"]: p["attributes"]["profileType"]
                for p in self.profiles if p["attributes"]["profileState"] == "ACTIVE"}


def profile(pid, name, profile_type):
    return {"id": pid, "attributes": {"name": name, "profileType": profile_type,
                                      "profileState": "ACTIVE"}}


class ProvisionCapabilitiesTest(unittest.TestCase):
    def run_script(self, fake, *profiles):
        argv = ["provision_capabilities.py", "--bundle-id", BUNDLE, "--app-name", "HomeData",
                "--entitlements", str(ENTITLEMENTS)]
        for name, profile_type in profiles or (IOS, MAC):
            argv += ["--profile", f"{name}={profile_type}"]
        out = io.StringIO()
        with mock.patch.object(pc, "api", fake.api), \
                mock.patch.object(pc, "make_token", lambda: "token"), \
                mock.patch.object(sys, "argv", argv), \
                contextlib.redirect_stdout(out):
            pc.main()
        return out.getvalue()

    def test_entitlements_need_homekit_and_icloud(self):
        self.assertEqual(pc.capabilities_for(ENTITLEMENTS), ["HOMEKIT", "ICLOUD"])

    def test_already_enabled_capabilities_are_not_written(self):
        fake = FakeASC(["HOMEKIT", "ICLOUD"], [profile("IOS1", *IOS), profile("MAC1", *MAC)])
        out = self.run_script(fake)
        self.assertEqual(fake.capability_writes(), [])
        self.assertIn("HOMEKIT already enabled — OK.", out)
        self.assertIn("ICLOUD already enabled — OK.", out)
        self.assertNotIn("A capability changed", out)
        self.assertEqual(fake.active_profiles(), dict([IOS, MAC]))

    def test_icloud_is_enabled_with_its_version_setting(self):
        fake = FakeASC(["HOMEKIT"], [profile("IOS1", *IOS), profile("MAC1", *MAC)])
        out = self.run_script(fake)
        self.assertEqual(fake.capability_writes(), [("POST", "/v1/bundleIdCapabilities")])
        self.assertEqual(fake.capability_bodies, [{
            "capabilityType": "ICLOUD",
            "settings": [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}],
        }])
        self.assertIn("ICLOUD ENABLED on the App ID.", out)

    def test_capabilities_without_settings_send_none(self):
        fake = FakeASC(["ICLOUD"])
        self.run_script(fake)
        self.assertEqual(fake.capability_bodies, [{"capabilityType": "HOMEKIT"}])

    def test_capability_change_regenerates_every_app_store_sibling(self):
        # A run that names only the iOS profile still regenerates the Mac one
        # (and leaves development profiles alone) once the App ID changed.
        fake = FakeASC(["HOMEKIT"], [
            profile("IOS1", *IOS), profile("MAC1", *MAC),
            profile("DEV1", "HomeData Development", "IOS_APP_DEVELOPMENT"),
        ])
        out = self.run_script(fake, IOS)
        self.assertIn("A capability changed", out)
        self.assertIn(("DELETE", "/v1/profiles/IOS1"), fake.calls)
        self.assertIn(("DELETE", "/v1/profiles/MAC1"), fake.calls)
        self.assertNotIn(("DELETE", "/v1/profiles/DEV1"), fake.calls)
        self.assertEqual(fake.active_profiles(), {
            "HomeData AppStore": "IOS_APP_STORE",
            "HomeData Mac AppStore": "MAC_CATALYST_APP_STORE",
            "HomeData Development": "IOS_APP_DEVELOPMENT",
        })

    def test_no_capability_change_regenerates_only_the_named_profiles(self):
        fake = FakeASC(["HOMEKIT", "ICLOUD"], [profile("IOS1", *IOS), profile("MAC1", *MAC)])
        self.run_script(fake, IOS)
        self.assertIn(("DELETE", "/v1/profiles/IOS1"), fake.calls)
        self.assertNotIn(("DELETE", "/v1/profiles/MAC1"), fake.calls)
        self.assertIn("MAC1", [p["id"] for p in fake.profiles])

    def test_capability_list_failure_stops_before_any_write(self):
        fake = FakeASC(["HOMEKIT", "ICLOUD"])
        real = fake.api

        def failing(method, path, token, body=None, query=None):
            if path.endswith("/bundleIdCapabilities") and method == "GET":
                return 500, {"errors": [{"detail": "boom"}]}
            return real(method, path, token, body, query)

        fake.api = failing
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            self.run_script(fake)
        self.assertEqual([c for c in fake.calls if c[0] != "GET"], [])


if __name__ == "__main__":
    unittest.main()
