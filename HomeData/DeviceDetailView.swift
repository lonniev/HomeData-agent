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
    @State private var identifySent = false
    @State private var showingAllActivity = false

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
                        activitySection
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
            ValueRow("Name", id.name)
            ValueRow("Room", id.room.isEmpty ? "No room" : id.room)
            ValueRow("Category", id.category)
            ValueRow("Manufacturer", id.manufacturer)
            ValueRow("Model", id.model)
            ValueRow("Serial", id.serialNumber)
            ValueRow("Firmware", id.firmware)
            ValueRow("Hardware", id.hardware)
            ValueRow("Reachable", id.reachable ? "Yes" : "No")
            ValueRow("Bridged", id.bridged ? (id.bridge.map { "Yes, via \($0)" } ?? "Yes") : "No")
            ValueRow("HomeKit ID", id.uniqueIdentifier, copy: true)
            ValueRow("Device ID", id.deviceID, copy: true)
        }
    }

    private func networkSection(_ id: DeviceIdentity) -> some View {
        Section("Network") {
            if let node = id.matterNodeID {
                ValueRow("Matter node", String(node), copy: true)
            }
            ValueRow("IP address", "Not available from HomeKit")
            ValueRow("MAC address", "Not available from HomeKit")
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

    private var activitySection: some View {
        Section {
            let entries = agent.deviceLogs[deviceID]?.entries ?? []
            if entries.isEmpty {
                Text("Nothing yet.").foregroundStyle(.secondary)
            }
            ForEach(showingAllActivity ? entries : Array(entries.prefix(5))) { ActivityRow(entry: $0) }
            if entries.count > 5 && !showingAllActivity {
                Button("Show all") { showingAllActivity = true }
            }
        } header: {
            Text("Activity")
        } footer: {
            Text("Times only changes made in this app. Kept on this device until the app restarts.")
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

/// A labeled value, monospaced with a copy button when it is an identifier
/// worth comparing or pasting elsewhere; "—" when there is none.
struct ValueRow: View {
    let label: String
    let value: String?
    let copy: Bool
    @State private var copied = false

    init(_ label: String, _ value: String?, copy: Bool = false) {
        self.label = label
        self.value = value
        self.copy = copy
    }

    var body: some View {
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
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy \(label)")
                }
            }
        }
    }
}
