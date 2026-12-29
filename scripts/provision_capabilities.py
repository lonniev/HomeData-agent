"""Register the App ID, enable the capabilities its entitlements need, and
(re)create the App Store distribution profiles TestFlight signs with.

Adapted from tollbooth-pricing-studio's scripts/provision_capabilities.py.
Run through the provision-capabilities workflow: once before the first
TestFlight build, and again after any entitlement change. Idempotent: an
existing App ID and an already-enabled capability are success.

Re-enabling a capability that is already on still modifies the App ID, and
Apple then marks every OTHER profile of that App ID invalid ("profile
ping-pong" between "HomeData AppStore" and "HomeData Mac AppStore", as
tollbooth-pricing-studio found). So the script reads the App ID's
capabilities first and enables only the missing ones, and a run that does
change a capability regenerates every App Store profile of the App ID, not
only the ones named with --profile.

Steps:
  1. Find the bundle ID resource for --bundle-id, registering it (UNIVERSAL,
     so it covers iPadOS and the Mac Catalyst build) when it does not exist.
  2. Read the capabilities already enabled on the App ID, and enable only
     the ones the entitlements file declares that are missing.
  3. Find the newest valid Apple Distribution certificate. It signs both the
     iPadOS app and the Mac Catalyst app.
  4. For each --profile NAME=TYPE, and when step 2 enabled a capability also
     for every other App Store profile of the App ID: delete any profile with
     that name (profiles are immutable) and create a fresh one with the same
     name, so the project's PROVISIONING_PROFILE_SPECIFIER and the
     ExportOptions plists keep working unchanged.

App Sandbox and outgoing network (the Mac entitlements) are not App ID
capabilities: the sandbox profile carries them without registration.
"""

from __future__ import annotations

import argparse
import plistlib
from datetime import datetime, timezone
from pathlib import Path

from asc_common import api, fail, first_error_detail, make_token

#: Entitlement key -> App Store Connect capability type. iCloud key-value
#: storage needs only the ICLOUD capability, no container.
CAPABILITY_FOR_ENTITLEMENT = {
    "com.apple.developer.homekit": "HOMEKIT",
    "com.apple.developer.ubiquity-kvstore-identifier": "ICLOUD",
}

#: Capability type -> the settings App Store Connect needs to enable it.
#: ICLOUD_VERSION XCODE_6 is the current iCloud (the portal's "Xcode 6 and
#: later"); key-value storage comes with it.
CAPABILITY_SETTINGS = {
    "ICLOUD": [{"key": "ICLOUD_VERSION", "options": [{"key": "XCODE_6"}]}],
}


def capabilities_for(entitlements: Path) -> list[str]:
    """The capability types the entitlements file needs, in a stable order."""
    declared = plistlib.loads(entitlements.read_bytes())
    return [cap for key, cap in CAPABILITY_FOR_ENTITLEMENT.items() if key in declared]


def find_or_register_bundle_id(token: str, identifier: str, name: str) -> str:
    status, data = api("GET", "/v1/bundleIds", token,
                       query={"filter[identifier]": identifier})
    if status != 200:
        fail(f"Could not list bundle IDs (HTTP {status}).", data)
    matches = [b for b in data.get("data", [])
               if b["attributes"].get("identifier") == identifier]
    if matches:
        print(f"App ID {identifier} exists ({matches[0]['attributes'].get('platform')}).")
        return matches[0]["id"]
    status, data = api("POST", "/v1/bundleIds", token, body={
        "data": {
            "type": "bundleIds",
            "attributes": {"identifier": identifier, "name": name,
                           "platform": "UNIVERSAL"},
        }
    })
    if status != 201:
        fail(f"Could not register App ID {identifier} (HTTP {status}): "
             f"{first_error_detail(data)}", data)
    print(f"Registered App ID {identifier} (UNIVERSAL).")
    return data["data"]["id"]


def enabled_capabilities(token: str, bundle_resource_id: str) -> set[str]:
    """The capability types already enabled on the App ID. No `limit`: App
    Store Connect rejects paging on this relationship with HTTP 400."""
    status, data = api(
        "GET", f"/v1/bundleIds/{bundle_resource_id}/bundleIdCapabilities", token,
        query={"fields[bundleIdCapabilities]": "capabilityType"},
    )
    if status != 200:
        fail(f"Could not list the App ID's capabilities (HTTP {status}).", data)
    return {c["attributes"].get("capabilityType") for c in data.get("data", [])}


def app_store_profiles(token: str, bundle_resource_id: str) -> dict[str, str]:
    """Name -> profileType of every App Store profile of the App ID."""
    status, data = api(
        "GET", f"/v1/bundleIds/{bundle_resource_id}/profiles", token,
        query={"fields[profiles]": "name,profileType", "limit": "200"},
    )
    if status != 200:
        fail(f"Could not list the App ID's profiles (HTTP {status}).", data)
    return {p["attributes"]["name"]: p["attributes"]["profileType"]
            for p in data.get("data", [])
            if p["attributes"].get("profileType", "").endswith("_APP_STORE")}


def enable_capability(token: str, bundle_resource_id: str, capability: str) -> bool:
    """Enable a missing capability. Returns True if the App ID changed."""
    attributes = {"capabilityType": capability}
    if capability in CAPABILITY_SETTINGS:
        attributes["settings"] = CAPABILITY_SETTINGS[capability]
    status, data = api("POST", "/v1/bundleIdCapabilities", token, body={
        "data": {
            "type": "bundleIdCapabilities",
            "attributes": attributes,
            "relationships": {
                "bundleId": {
                    "data": {"type": "bundleIds", "id": bundle_resource_id}
                }
            },
        }
    })
    if status == 201:
        print(f"{capability} ENABLED on the App ID.")
        return True
    detail = first_error_detail(data)
    if status in (400, 409) and ("already" in detail.lower() or "duplicate" in detail.lower()):
        print(f"{capability} already enabled — OK.")
        return False
    fail(f"Could not enable {capability} (HTTP {status}): {detail}", data)


def find_distribution_cert(token: str) -> str:
    status, data = api("GET", "/v1/certificates", token, query={
        "filter[certificateType]": "DISTRIBUTION",
        "limit": "20",
    })
    if status != 200:
        fail(f"Could not list certificates (HTTP {status}).", data)
    now = datetime.now(timezone.utc)
    certs = sorted(data.get("data", []),
                   key=lambda c: c["attributes"].get("expirationDate", ""),
                   reverse=True)
    for cert in certs:
        expires = cert["attributes"].get("expirationDate", "")
        try:
            if datetime.fromisoformat(expires.replace("Z", "+00:00")) > now:
                print(f"Using distribution certificate {cert['id']} "
                      f"(expires {expires}).")
                return cert["id"]
        except ValueError:
            continue
    fail("No valid Apple Distribution certificate found.")


def delete_stale_profiles(token: str, name: str) -> None:
    status, data = api("GET", "/v1/profiles", token,
                       query={"filter[name]": name})
    if status != 200:
        fail(f"Could not list profiles (HTTP {status}).", data)
    for profile in data.get("data", []):
        pid = profile["id"]
        status, resp = api("DELETE", f"/v1/profiles/{pid}", token)
        if status not in (204, 404):
            fail(f"Could not delete stale profile {pid} (HTTP {status}).", resp)
        print(f"Deleted stale profile {pid} ('{name}').")


def create_profile(token: str, name: str, bundle_resource_id: str, cert_id: str,
                   profile_type: str) -> None:
    status, data = api("POST", "/v1/profiles", token, body={
        "data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": profile_type},
            "relationships": {
                "bundleId": {
                    "data": {"type": "bundleIds", "id": bundle_resource_id}
                },
                "certificates": {
                    "data": [{"type": "certificates", "id": cert_id}]
                },
            },
        }
    })
    if status != 201:
        fail(f"Could not create profile '{name}' (HTTP {status}): "
             f"{first_error_detail(data)}", data)
    attrs = data["data"]["attributes"]
    print(f"Created {profile_type} profile '{attrs['name']}' "
          f"(id {data['data']['id']}, expires {attrs.get('expirationDate')}).")


def parse_profile(spec: str) -> tuple[str, str]:
    name, sep, profile_type = spec.rpartition("=")
    if not sep or not name or not profile_type:
        raise argparse.ArgumentTypeError(f"expected NAME=TYPE, got '{spec}'")
    return name, profile_type


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--app-name", required=True,
                        help="Name for the App ID when it has to be registered.")
    parser.add_argument("--entitlements", required=True, type=Path)
    parser.add_argument("--profile", required=True, action="append", type=parse_profile,
                        metavar="NAME=TYPE",
                        help="Profile to (re)create, e.g. 'HomeData AppStore=IOS_APP_STORE'.")
    args = parser.parse_args()

    token = make_token()
    bundle_resource_id = find_or_register_bundle_id(token, args.bundle_id, args.app_name)
    already_enabled = enabled_capabilities(token, bundle_resource_id)
    # Listed before any capability change, which can invalidate profiles.
    siblings = app_store_profiles(token, bundle_resource_id)
    capability_changed = False
    for capability in capabilities_for(args.entitlements):
        if capability in already_enabled:
            print(f"{capability} already enabled — OK.")
        elif enable_capability(token, bundle_resource_id, capability):
            capability_changed = True

    # The named profiles always; every other App Store profile of the App ID
    # too when a capability change invalidated it.
    targets = dict(args.profile)
    if capability_changed:
        print("A capability changed, so every App Store profile of this App ID "
              "is regenerated.")
        for name, profile_type in siblings.items():
            targets.setdefault(name, profile_type)

    cert_id = find_distribution_cert(token)
    for name, profile_type in targets.items():
        delete_stale_profiles(token, name)
        create_profile(token, name, bundle_resource_id, cert_id, profile_type)
    print("Done. The next testflight.yml run fetches these profiles automatically.")


if __name__ == "__main__":
    main()
