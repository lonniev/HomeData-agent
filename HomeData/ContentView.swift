import HomeDataCore
import HomeDataNostr
import SwiftUI
import UIKit

/// The main screen: a compact status dashboard with the home's rooms and
/// device tiles, laid out like Apple's Home app. Settings opens from the gear.
struct ContentView: View {
    @Environment(Agent.self) private var agent
    @State private var showingSettings = false
    @State private var selected: PlacedDevice?
    @State private var selectedRelay: RelayHealth?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    StatusStrip(selectedRelay: $selectedRelay)
                    if let problem = agent.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.red)
                    }
                    ForEach(rooms, id: \.key) { room in
                        RoomSection(room: room, selected: $selected)
                    }
                    if agent.devices.isEmpty {
                        ContentUnavailableView("No snapshot yet", systemImage: "sensor",
                                               description: Text("Devices appear after the first snapshot."))
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("HomeData")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(item: $selected) { DeviceDetailView(placed: $0) }
            .sheet(item: $selectedRelay) { RelayDetailView(url: $0.url) { selectedRelay = nil } }
            .task {
                while !Task.isCancelled {
                    await agent.refreshRelays()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
    }

    private var rooms: [Room] {
        Dictionary(grouping: agent.devices, by: { $0.roomID ?? "" })
            .map { Room(key: $0.key, id: $0.key.isEmpty ? nil : $0.key,
                        name: $0.value.first?.device.room ?? "",
                        devices: $0.value.sorted { $0.device.accessory < $1.device.accessory }) }
            .sorted { ($0.name.isEmpty ? "~" : $0.name) < ($1.name.isEmpty ? "~" : $1.name) }
    }
}

struct Room: Identifiable {
    var key: String
    /// `HMRoom.uniqueIdentifier`; `nil` for accessories in no room.
    var id: String?
    var name: String
    var devices: [PlacedDevice]
}

/// Identity, last and next publish, and relay health in one row of tiles.
struct StatusStrip: View {
    @Environment(Agent.self) private var agent
    @Binding var selectedRelay: RelayHealth?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            StatusTile(title: "Agent", systemImage: "person.crop.circle") {
                Text(agent.settings.agentNip05.isEmpty ? KeyEntry.shorten(agent.npub) : agent.settings.agentNip05)
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                if !agent.settings.agentNip05.isEmpty {
                    Text(KeyEntry.shorten(agent.npub)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                if let warning = nip05Warning {
                    Text(warning).font(.caption2).foregroundStyle(.orange).lineLimit(3)
                }
            }
            StatusTile(title: "Last published", systemImage: "clock") {
                if agent.isPublisher {
                    Text(agent.lastPublished?.stamp ?? "Not yet").font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.6)
                } else {
                    Text("Standing by").font(.headline)
                    Text("Publishing from \(agent.publisherName)").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            StatusTile(title: "Next publish", systemImage: "clock.arrow.circlepath") {
                if let next = agent.nextPublish {
                    Text(next, style: .relative).font(.headline)
                } else {
                    Text("—").font(.headline)
                }
            }
            if let reads = agent.reads {
                StatusTile(title: "HomeKit reads", systemImage: "sensor") {
                    Text(reads.summary).font(.caption).lineLimit(3)
                    if reads.refusedInBackground {
                        Text("HomeKit refuses reads while HomeData is in the background; notified changes still arrive. Keep its window open for fresh reads.")
                            .font(.caption2).foregroundStyle(.orange).lineLimit(4)
                    }
                }
            }
            StatusTile(title: "Relays", systemImage: "antenna.radiowaves.left.and.right") {
                ForEach(agent.relays) { relay in
                    relayRow(relay)
                }
            }
        }
    }

    /// Green when the relay is connected and took the whole last batch, amber
    /// when it did not take some of it, red when it is down or refuses the agent.
    private func relayRow(_ relay: RelayHealth) -> some View {
        let batch = agent.relayLog(relay.url)?.entries.first?.event
        let short = batch.map { !$0.refused.isEmpty } ?? false
        let color: Color = !relay.connected || relay.refused != nil ? .red : short ? .orange : .green
        return Button {
            selectedRelay = relay
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.host(relay.url)).font(.caption).lineLimit(1)
                    if let refused = relay.refused {
                        Text(refused).font(.caption2).foregroundStyle(.red).lineLimit(2)
                    }
                    if short, let batch {
                        Text(batch.title).font(.caption2).foregroundStyle(.orange).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows what this relay said about recent reports")
    }

    static func host(_ url: String) -> String {
        URL(string: url)?.host() ?? url
    }

    /// Shown when the agent's NIP-05 does not name this agent's key.
    private var nip05Warning: String? {
        let name = agent.settings.agentNip05
        guard let identifier = Nip05Identifier.parse(name) else { return nil }
        switch agent.nip05Check {
        case .otherKey: return "\(identifier.domain) lists \(name) for another key"
        case .unlisted: return "\(identifier.domain) does not list \(name)"
        case .verified, .unreachable, nil: return nil
        }
    }
}

private struct StatusTile<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage).font(.caption).foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A room's name, its include/exclude control, and its device tiles.
private struct RoomSection: View {
    @Environment(Agent.self) private var agent
    let room: Room
    @Binding var selected: PlacedDevice?

    private var roomExcluded: Bool { agent.settings.selection.isRoomExcluded(room.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(room.name.isEmpty ? "No room" : room.name)
                    .font(.title3.bold())
                    .strikethrough(roomExcluded)
                    .foregroundStyle(roomExcluded ? .secondary : .primary)
                Spacer()
                if let id = room.id {
                    IncludeButton(included: !roomExcluded, label: roomExcluded ? "Include room" : "Exclude room") {
                        agent.setRoom(id, included: roomExcluded)
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(room.devices) { DeviceTile(placed: $0, selected: $selected) }
            }
        }
    }
}

/// One accessory as a card: its name, its primary reading, and, when the
/// accessory has a writable power characteristic, its On/Off toggle. Tap the
/// card to open its identity and controls; the eye button includes or excludes
/// it. Excluded cards are dimmed and struck through; unreachable ones are dimmed.
private struct DeviceTile: View {
    @Environment(Agent.self) private var agent
    let placed: PlacedDevice
    @Binding var selected: PlacedDevice?

    /// The state the toggle shows while a change is on its way, or after one succeeded.
    @State private var pendingOn: Bool?
    @State private var switching = false
    @State private var failure: String?

    private var device: Device { placed.device }
    private var excluded: Bool {
        !agent.settings.selection.includes(deviceID: device.deviceID, roomID: placed.roomID)
    }
    private var excludedAlone: Bool { agent.settings.selection.excludedDevices.contains(device.deviceID) }
    private var isOn: Bool { pendingOn ?? placed.powerOn ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                selected = placed
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        deviceIcon
                        Spacer()
                        if !device.reachable {
                            Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                        }
                        if let level = device.battery?.level {
                            Label("\(level)%", systemImage: device.battery?.low == true ? "battery.25" : "battery.100")
                                .font(.caption2)
                        }
                    }
                    Text(device.accessory).font(.subheadline.weight(.semibold)).strikethrough(excluded).lineLimit(2)
                    primaryReading
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(device.accessory), \(excluded ? "excluded" : "included")")
            .accessibilityHint("Shows this device's identity and controls")
            HStack {
                if placed.hasPowerToggle { powerToggle }
                if let failure {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .help(failure)
                        .accessibilityLabel(failure)
                }
                Spacer()
            }
            .frame(minHeight: 28)
            .padding(.trailing, 28)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .opacity(excluded ? 0.4 : (device.reachable ? 1 : 0.6))
        .overlay(alignment: .bottomTrailing) {
            IncludeButton(included: !excludedAlone,
                          label: excludedAlone ? "Include \(device.accessory)" : "Exclude \(device.accessory)") {
                agent.setDevice(device.deviceID, included: excludedAlone)
            }
            .padding(12)
        }
        .onChange(of: placed) {
            if !switching { pendingOn = nil }
        }
    }

    /// The device's sensor or device icon, in gold, or in the alert color when
    /// it is open, unlocked, or has detected something. Decorative: the reading
    /// text beside it already says the value.
    private var deviceIcon: some View {
        let icon = DeviceIcon.icon(for: device, primaryService: placed.primaryService,
                                   primaryServiceType: placed.primaryServiceType, powerOn: pendingOn)
        return Image(systemName: icon.symbol)
            .font(.title3)
            .foregroundStyle(icon.alert ? Color.sensorAlert : Color.sensorGold)
            .accessibilityHidden(true)
    }

    /// The device's primary reading, large, or "—" with why there is none.
    @ViewBuilder
    private var primaryReading: some View {
        switch PrimaryReading.select(for: device, primaryService: placed.primaryService,
                                     primaryServiceType: placed.primaryServiceType) {
        case .reading(let choice):
            Text(text(choice)).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        case .missing(let reason):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("—").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                Text(reason == .unreachable ? "Unreachable" : "Stale").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    /// The reading's text. While the toggle's change is on its way, an On/Off
    /// reading follows the toggle.
    private func text(_ choice: PrimaryReading.Choice) -> String {
        if let pendingOn, case .reading(let reading) = choice,
           [DeviceControls.powerState, DeviceControls.active].contains(where: {
               $0.caseInsensitiveCompare(reading.characteristicType) == .orderedSame
           }) {
            return pendingOn ? String(localized: "On") : String(localized: "Off")
        }
        switch PrimaryReading.display(choice) {
        case .measurement(let text), .text(let text): return text
        case .state(let state): return state.label
        }
    }

    /// The main On/Off toggle. It flips at once, and flips back with a small
    /// error mark if the accessory refuses or does not answer in time.
    private var powerToggle: some View {
        Toggle("Power", isOn: Binding(get: { isOn }, set: { setPower($0) }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(switching || !device.reachable)
            .accessibilityLabel("Power \(device.accessory)")
    }

    private func setPower(_ on: Bool) {
        let previous = pendingOn
        pendingOn = on
        switching = true
        failure = nil
        let deviceID = device.deviceID
        Task {
            do {
                if let confirmed = try await agent.setPower(on, of: deviceID) { pendingOn = confirmed }
            } catch {
                pendingOn = previous
                failure = (error as? ControlFailure)?.message ?? ControlFailure.failed.message
            }
            switching = false
        }
    }
}

extension PrimaryReading.State {
    /// The state's word on a card.
    var label: String {
        switch self {
        case .on: String(localized: "On")
        case .off: String(localized: "Off")
        case .active: String(localized: "Active")
        case .inactive: String(localized: "Inactive")
        case .locked: String(localized: "Locked")
        case .unlocked: String(localized: "Unlocked")
        case .jammed: String(localized: "Jammed")
        case .closed: String(localized: "Closed")
        case .open: String(localized: "Open")
        case .opening: String(localized: "Opening")
        case .closing: String(localized: "Closing")
        case .stopped: String(localized: "Stopped")
        case .detected: String(localized: "Detected")
        case .clear: String(localized: "Clear")
        case .leak: String(localized: "Leak")
        case .dry: String(localized: "Dry")
        case .smoke: String(localized: "Smoke")
        case .noSmoke: String(localized: "No smoke")
        case .carbonMonoxide: String(localized: "CO detected")
        case .carbonMonoxideNormal: String(localized: "CO normal")
        case .carbonDioxide: String(localized: "CO₂ detected")
        case .carbonDioxideNormal: String(localized: "CO₂ normal")
        case .inUse: String(localized: "In use")
        case .notInUse: String(localized: "Not in use")
        case .heating: String(localized: "Heating")
        case .cooling: String(localized: "Cooling")
        case .idle: String(localized: "Idle")
        case .blowingAir: String(localized: "Blowing")
        case .purifyingAir: String(localized: "Purifying")
        case .humidifying: String(localized: "Humidifying")
        case .dehumidifying: String(localized: "Dehumidifying")
        case .airQualityUnknown: String(localized: "Unknown")
        case .excellent: String(localized: "Excellent")
        case .good: String(localized: "Good")
        case .fair: String(localized: "Fair")
        case .inferior: String(localized: "Inferior")
        case .poor: String(localized: "Poor")
        case .armedStay: String(localized: "Armed (stay)")
        case .armedAway: String(localized: "Armed (away)")
        case .armedNight: String(localized: "Armed (night)")
        case .disarmed: String(localized: "Disarmed")
        case .alarmTriggered: String(localized: "Alarm")
        case .fixed: String(localized: "Fixed")
        case .swinging: String(localized: "Swinging")
        case .unknown: String(localized: "Unknown")
        }
    }
}

private struct IncludeButton: View {
    let included: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: included ? "eye" : "eye.slash")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

extension Date {
    /// A displayed date and time, always with its 4-digit year.
    var stamp: String {
        formatted(.dateTime.year().month(.abbreviated).day().hour().minute())
    }
}

extension Color {
    /// Warm gold for a card's sensor icon, as on the HomeData site
    /// (`--hd-gold`: #b9770e in light mode, #f2b33d in dark mode).
    static let sensorGold = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xF2 / 255, green: 0xB3 / 255, blue: 0x3D / 255, alpha: 1)
            : UIColor(red: 0xB9 / 255, green: 0x77 / 255, blue: 0x0E / 255, alpha: 1)
    })

    /// Alert red for an open, unlocked or triggered sensor icon, as on the
    /// HomeData site (`--hd-roof`: #d42a33 in light mode, #f0525a in dark mode).
    static let sensorAlert = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xF0 / 255, green: 0x52 / 255, blue: 0x5A / 255, alpha: 1)
            : UIColor(red: 0xD4 / 255, green: 0x2A / 255, blue: 0x33 / 255, alpha: 1)
    })
}
