import HomeDataCore
import SwiftUI
import UIKit

/// A device's identity as HomeKit exposes it, with the local On/Off toggle and
/// Identify button for confirming which physical device it is.
struct DeviceDetailView: View {
    @Environment(Agent.self) private var agent
    @Environment(\.dismiss) private var dismiss
    let placed: PlacedDevice

    @State private var identity: DeviceIdentity?
    @State private var missing = false
    @State private var isOn = false
    @State private var busy = false
    @State private var message: String?
    @State private var copied: String?
    @State private var identifySent = false

    private var deviceID: String { placed.device.deviceID }
    private var excludedAlone: Bool { agent.settings.selection.excludedDevices.contains(deviceID) }
    private var excludedByRoom: Bool {
        !excludedAlone && !agent.settings.selection.includes(deviceID: deviceID, roomID: placed.roomID)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let identity {
                    List {
                        identitySection(identity)
                        networkSection(identity)
                        controlsSection(identity)
                        publishSection
                    }
                } else if missing {
                    ContentUnavailableView("Device not found", systemImage: "questionmark.circle",
                                           description: Text("This device is no longer in the home."))
                } else {
                    ProgressView("Reading device…")
                }
            }
            .navigationTitle(placed.device.accessory)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task { await load() }
    }

    private func identitySection(_ id: DeviceIdentity) -> some View {
        Section("Identity") {
            row("Name", id.name)
            row("Room", id.room.isEmpty ? "No room" : id.room)
            row("Category", id.category)
            row("Manufacturer", id.manufacturer)
            row("Model", id.model)
            row("Serial", id.serialNumber)
            row("Firmware", id.firmware)
            row("Hardware", id.hardware)
            row("Reachable", id.reachable ? "Yes" : "No")
            row("Bridged", id.bridged ? (id.bridge.map { "Yes, via \($0)" } ?? "Yes") : "No")
            row("HomeKit ID", id.uniqueIdentifier, copy: true)
            row("Device ID", id.deviceID, copy: true)
        }
    }

    private func networkSection(_ id: DeviceIdentity) -> some View {
        Section("Network") {
            if let node = id.matterNodeID {
                row("Matter node", String(node), copy: true)
            }
            row("IP address", "Not available from HomeKit")
            row("MAC address", "Not available from HomeKit")
        }
    }

    @ViewBuilder
    private func controlsSection(_ id: DeviceIdentity) -> some View {
        if id.hasPowerToggle || id.canIdentify {
            Section {
                if id.hasPowerToggle {
                    Toggle("Power", isOn: Binding(get: { isOn }, set: { setPower($0) }))
                        .disabled(busy || !id.reachable)
                }
                if id.canIdentify {
                    Button {
                        identify()
                    } label: {
                        Label("Identify", systemImage: "light.beacon.max")
                    }
                    .disabled(busy || !id.reachable)
                }
                if busy { ProgressView() }
                if identifySent && !busy {
                    Text("Identify sent. Look for the device that responds.").font(.caption).foregroundStyle(.secondary)
                }
                if !id.reachable {
                    Text("Device is unreachable.").font(.caption).foregroundStyle(.secondary)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Controls")
            } footer: {
                Text("Local only. Nothing here is published.")
            }
        }
    }

    private var publishSection: some View {
        Section {
            Toggle("Include in snapshots", isOn: Binding(
                get: { !excludedAlone && !excludedByRoom },
                set: { agent.setDevice(deviceID, included: $0) }
            ))
            .disabled(excludedByRoom)
        } footer: {
            if excludedByRoom { Text("Excluded with its room.") }
        }
    }

    private func row(_ label: String, _ value: String?, copy: Bool = false) -> some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                Text(value ?? "—")
                    .font(copy ? .callout.monospaced() : .callout)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                if copy, let value {
                    Button {
                        UIPasteboard.general.string = value
                        copied = label
                    } label: {
                        Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy \(label)")
                }
            }
        }
    }

    private func load() async {
        identity = await agent.identity(of: deviceID)
        missing = identity == nil
        isOn = identity?.isOn ?? false
    }

    private func setPower(_ on: Bool) {
        let previous = isOn
        isOn = on
        busy = true
        message = nil
        Task {
            do {
                if let confirmed = try await agent.setPower(on, of: deviceID) { isOn = confirmed }
            } catch {
                isOn = previous
                message = (error as? ControlFailure)?.message ?? ControlFailure.failed.message
            }
            busy = false
        }
    }

    private func identify() {
        busy = true
        message = nil
        identifySent = false
        Task {
            do {
                try await agent.identify(deviceID)
                identifySent = true
                message = nil
            } catch {
                message = (error as? ControlFailure)?.message ?? ControlFailure.failed.message
            }
            busy = false
        }
    }
}
