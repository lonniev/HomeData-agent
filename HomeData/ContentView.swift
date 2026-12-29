import HomeDataCore
import SwiftUI

struct ContentView: View {
    @Environment(Agent.self) private var agent
    @State private var newOwner = ""
    @State private var newReader = ""
    @State private var newRelay = ""
    @State private var entryProblem: String?

    var body: some View {
        @Bindable var agent = agent
        NavigationStack {
            Form {
                Section("Agent") {
                    LabeledContent("npub") {
                        Text(agent.npub).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    LabeledContent("Last published",
                                   value: agent.lastPublished?.formatted(date: .abbreviated, time: .standard) ?? "Not yet")
                    if let problem = agent.problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }

                Section {
                    ForEach(agent.settings.owners, id: \.self) { npub in
                        Text(npub).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    .onDelete { agent.settings.owners.remove(atOffsets: $0) }
                    entry("Owner npub", text: $newOwner, add: agent.addOwner)
                } header: {
                    Text("Owners")
                } footer: {
                    Text("At least one. Readers serve this home's snapshots only to its owners.")
                }

                Section("Readers") {
                    ForEach(agent.settings.readers, id: \.self) { npub in
                        Text(npub).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    .onDelete { agent.settings.readers.remove(atOffsets: $0) }
                    entry("Reader npub", text: $newReader, add: agent.addReader)
                }

                Section("Relays") {
                    ForEach(agent.settings.relays, id: \.self) { Text($0) }
                        .onDelete { agent.settings.relays.remove(atOffsets: $0) }
                    entry("wss://relay.example", text: $newRelay, add: agent.addRelay)
                }

                Section("Publishing") {
                    Stepper("Every \(agent.publishMinutes) min", value: $agent.publishMinutes, in: 1...60)
                }

                ForEach(rooms(of: agent.devices), id: \.name) { room in
                    Section(room.name.isEmpty ? "No room" : room.name) {
                        ForEach(room.devices, id: \.deviceID, content: DeviceRow.init)
                    }
                }
            }
            .navigationTitle("HomeData")
            .toolbar { EditButton() }
        }
    }

    private func entry(_ prompt: String, text: Binding<String>, add: @escaping (String) throws -> Void) -> some View {
        VStack(alignment: .leading) {
            HStack {
                TextField(prompt, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") {
                    do {
                        try add(text.wrappedValue)
                        text.wrappedValue = ""
                        entryProblem = nil
                    } catch {
                        entryProblem = "Not valid: \(text.wrappedValue)"
                    }
                }
                .disabled(text.wrappedValue.isEmpty)
            }
            if let entryProblem, !text.wrappedValue.isEmpty {
                Text(entryProblem).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func rooms(of devices: [Device]) -> [(name: String, devices: [Device])] {
        Dictionary(grouping: devices, by: \.room)
            .map { (name: $0.key, devices: $0.value.sorted { $0.accessory < $1.accessory }) }
            .sorted { $0.name < $1.name }
    }
}

private struct DeviceRow: View {
    let device: Device

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(device.accessory)
                if !device.reachable {
                    Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                }
                Spacer()
                if let level = device.battery?.level {
                    Label("\(level)%", systemImage: device.battery?.low == true ? "battery.25" : "battery.100")
                        .font(.caption)
                }
            }
            ForEach(Array(device.readings.enumerated()), id: \.offset) { _, reading in
                Text("\(reading.name): \(display(reading))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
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
