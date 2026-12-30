import HomeDataCore
import HomeDataNostr
import SwiftUI

/// The main screen: a compact status dashboard with the home's rooms and
/// device tiles, laid out like Apple's Home app. Settings opens from the gear.
struct ContentView: View {
    @Environment(Agent.self) private var agent
    @State private var showingSettings = false
    @State private var selected: PlacedDevice?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    StatusStrip()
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
private struct StatusStrip: View {
    @Environment(Agent.self) private var agent

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            StatusTile(title: "Agent", systemImage: "person.crop.circle") {
                Text(agent.settings.agentNip05.isEmpty ? KeyEntry.shorten(agent.npub) : agent.settings.agentNip05)
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                if !agent.settings.agentNip05.isEmpty {
                    Text(KeyEntry.shorten(agent.npub)).font(.caption2.monospaced()).foregroundStyle(.secondary)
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
                    HStack(spacing: 6) {
                        Circle().fill(relay.connected ? .green : .red).frame(width: 8, height: 8)
                        Text(Self.host(relay.url)).font(.caption).lineLimit(1)
                    }
                }
            }
        }
    }

    static func host(_ url: String) -> String {
        URL(string: url)?.host() ?? url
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

/// One accessory as a tile. Tap to open its identity and controls; the eye
/// button includes or excludes it. Excluded tiles are dimmed and struck
/// through; unreachable ones are dimmed.
private struct DeviceTile: View {
    @Environment(Agent.self) private var agent
    let placed: PlacedDevice
    @Binding var selected: PlacedDevice?

    private var device: Device { placed.device }
    private var excluded: Bool {
        !agent.settings.selection.includes(deviceID: device.deviceID, roomID: placed.roomID)
    }
    private var excludedAlone: Bool { agent.settings.selection.excludedDevices.contains(device.deviceID) }

    var body: some View {
        Button {
            selected = placed
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "sensor")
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
                ForEach(Array(device.readings.prefix(3).enumerated()), id: \.offset) { _, reading in
                    Text("\(reading.name): \(display(reading))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .opacity(excluded ? 0.4 : (device.reachable ? 1 : 0.6))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            IncludeButton(included: !excludedAlone,
                          label: excludedAlone ? "Include \(device.accessory)" : "Exclude \(device.accessory)") {
                agent.setDevice(device.deviceID, included: excludedAlone)
            }
            .padding(12)
        }
        .accessibilityLabel("\(device.accessory), \(excluded ? "excluded" : "included")")
        .accessibilityHint("Shows this device's identity and controls")
    }

    private func display(_ reading: Reading) -> String {
        let value: String
        switch reading.value {
        case .number(let number): value = number.formatted()
        case .bool(let bool): value = bool ? "yes" : "no"
        case .string(let string): value = string
        case .null: value = "—"
        }
        return [value, reading.unit].compactMap { $0 }.joined(separator: " ")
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
