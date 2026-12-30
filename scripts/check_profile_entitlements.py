"""Check that a provisioning profile grants every entitlement the app signs with.

macOS refuses to launch an app whose signature claims a restricted entitlement
that its embedded provisioning profile does not grant ("the provisioning
profile is invalid"), and xcodebuild does not always catch it at archive time.
This compares the two, prints both, and exits non-zero on any gap, so a new
entitlement without a provision-capabilities rerun fails CI instead of
shipping an app that will not open.

  python3 scripts/check_profile_entitlements.py \\
      --entitlements HomeData/HomeData.entitlements \\
      --bundle-id com.tollbooth.dpyc.HomeData \\
      --profile HomeData.provisionprofile [--profile ...]

App Sandbox keys (com.apple.security.*) are not App ID capabilities and no
profile lists them, so they are reported but never required of the profile.
Standard library only: the profile's plist is read straight out of its CMS
envelope, so this runs on Linux without `security cms`.
"""

from __future__ import annotations

import argparse
import plistlib
import sys
from pathlib import Path

SANDBOX_PREFIX = "com.apple.security."


def profile_plist(raw: bytes) -> dict:
    """The property list inside a CMS-signed .provisionprofile/.mobileprovision."""
    start, end = raw.find(b"<?xml"), raw.find(b"</plist>")
    if start < 0 or end < 0:
        raise ValueError("no property list found in the profile")
    return plistlib.loads(raw[start:end + len(b"</plist>")])


def expand(value, variables: dict[str, str]):
    """Replace Xcode build-setting references such as $(CFBundleIdentifier)."""
    if isinstance(value, str):
        for name, replacement in variables.items():
            value = value.replace(f"$({name})", replacement)
        return value
    if isinstance(value, list):
        return [expand(v, variables) for v in value]
    return value


def _matches(wanted, granted) -> bool:
    if granted == "*":
        return True
    if isinstance(wanted, list):
        items = granted if isinstance(granted, list) else [granted]
        return all(any(_matches(w, g) for g in items) for w in wanted)
    if isinstance(wanted, str) and isinstance(granted, list):
        return any(_matches(wanted, g) for g in granted)
    if isinstance(wanted, str) and isinstance(granted, str) and granted.endswith("*"):
        return wanted.startswith(granted[:-1])
    return wanted == granted


def gaps(entitlements: dict, granted: dict) -> list[str]:
    """Each restricted entitlement the profile does not grant, as a message."""
    problems = []
    for key, wanted in sorted(entitlements.items()):
        if key.startswith(SANDBOX_PREFIX):
            continue
        if key not in granted:
            problems.append(f"{key} is not in the profile")
        elif not _matches(wanted, granted[key]):
            problems.append(f"{key} = {wanted!r} is not granted by {granted[key]!r}")
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--entitlements", required=True, type=Path)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--profile", required=True, type=Path, action="append")
    args = parser.parse_args(argv)

    declared = plistlib.loads(args.entitlements.read_bytes())
    failed = False
    for path in args.profile:
        profile = profile_plist(path.read_bytes())
        team = profile["TeamIdentifier"][0]
        variables = {"TeamIdentifierPrefix": f"{team}.", "AppIdentifierPrefix": f"{team}.",
                     "CFBundleIdentifier": args.bundle_id,
                     "PRODUCT_BUNDLE_IDENTIFIER": args.bundle_id}
        signed = {k: expand(v, variables) for k, v in declared.items()}
        granted = profile.get("Entitlements", {})
        print(f"Profile '{profile.get('Name')}' ({profile.get('UUID')}, "
              f"platforms {profile.get('Platform')}) grants:")
        for key, value in sorted(granted.items()):
            print(f"  {key} = {value!r}")
        problems = gaps(signed, granted)
        for problem in problems:
            print(f"::error::{profile.get('Name')}: {problem}")
        if problems:
            failed = True
            print("Run the provision-capabilities workflow, then rebuild.")
        else:
            print("  -> covers every restricted entitlement in "
                  f"{args.entitlements}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
