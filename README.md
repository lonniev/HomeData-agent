# HomeData — agent

A monitor-only home SCADA for Apple Home. This repository is the **agent**: a
small SwiftUI app (Mac Catalyst and iPadOS, HomeKit entitlement) that runs in
the house, reads every sensor HomeKit exposes (Matter and Thread devices
included), and publishes snapshots to Nostr under its own npub. Each snapshot
is NIP-44 encrypted and NIP-59 gift-wrapped to every reader npub on an
allowlist kept in the app, so any Nostr client holding one of those keys can
read it; [HomeData-mcp](https://github.com/lonniev/HomeData-mcp) is one such
reader. The agent never controls a device.

The wire format is the agent's to define: see [SPEC.md](SPEC.md).
