# HomeData — agent

A monitor-only home SCADA for Apple Home. This repository is the **agent**: a
small SwiftUI app (Mac Catalyst and iPadOS, HomeKit entitlement) that runs in
the house, reads every sensor HomeKit exposes (Matter and Thread devices
included), and publishes Device Reports to Nostr under its own npub. Each Device Report
is NIP-44 encrypted and NIP-59 gift-wrapped to every reader npub on an
allowlist kept in the app, so any Nostr client holding one of those keys can
read it; [HomeData-mcp](https://github.com/lonniev/HomeData-mcp) is one such
reader. The agent never controls a device.

The wire format is the agent's to define: see [SPEC.md](SPEC.md).

## What is here

| Path | What it is |
|---|---|
| `HomeData.xcodeproj` | the app project, checked in like Pricing Studio's |
| `HomeData/` | the SwiftUI app: settings, the HomeKit reader and the publish loop |
| `LocalPackages/HomeDataKit` | the spec as code, unit-tested without HomeKit |
| `SPEC.md` | the wire format |

HomeDataKit has two libraries. **HomeDataCore** has no Apple-only imports: the
Device Report JSON, the uuid5 `device_id`, one report per device
under the NIP-44 limit, the wake rules and expiry. **HomeDataNostr** builds and opens the
gift wraps with [rust-nostr's Swift SDK](https://github.com/rust-nostr/nostr-sdk-swift)
(the library and minor version tollbooth-dpyc verifies with), talks to the
relays, and keeps the agent's key in the Keychain.

## Building it in Xcode

1. Open `HomeData.xcodeproj` in Xcode 26 or later. Xcode fetches the Swift
   packages on first open.
2. Debug signs automatically on the Tollbooth DPYC™ team (`JHPQNMW73Z`); Release
   signs for the App Store (see below).
   The HomeKit capability needs an Apple developer team: HomeKit will not run
   unsigned, and a personal team must have HomeKit enabled for the bundle id
   `com.tollbooth.dpyc.HomeData`.
3. Pick **My Mac (Mac Catalyst)** or an iPad and run. On first launch, allow
   HomeKit access when asked. The usage text says the app reads sensors and
   never controls a device.
4. Copy the agent's npub into each reader, add the readers' npubs to the app,
   and check the relays.

The app publishes only while it is running. On an iPad that means staying in
the foreground, so a dedicated iPad on power works best; on a Mac, leave it open.

To run the unit tests without Xcode: `swift test --package-path LocalPackages/HomeDataKit`.
HomeDataCore's tests run on Linux too; HomeDataNostr is built only on Apple
platforms, where rust-nostr's binary is.

CI (`.github/workflows/ci.yml`) builds the app for the iPadOS Simulator and Mac
Catalyst, Debug and Release, without signing, and runs the package tests on
macOS. Unsigned builds don't carry the HomeKit entitlement, so CI cannot show
that HomeKit grants access. That takes a signed run on a real Mac or iPad.

## Shipping to TestFlight

HomeKit only works in App Store or TestFlight builds, so TestFlight is how the
app reaches a real iPad or Mac. The workflows and `scripts/` helpers are
duplicated from tollbooth-pricing-studio.

- `provision-capabilities.yml` (run by hand): registers the App ID if needed,
  enables HomeKit, and recreates the `HomeData AppStore` and
  `HomeData Mac AppStore` profiles. Run it again after any entitlement change.
- `testflight.yml` (each push to main that touches the app, or by hand):
  archives, signs, and uploads the iPadOS build, plus the Mac Catalyst build
  when the `MAC_INSTALLER_CERT_P12_BASE64` secret exists. The build number is
  the workflow run number.
