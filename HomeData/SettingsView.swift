import HomeDataCore
import SwiftUI
#if targetEnvironment(macCatalyst)
import ServiceManagement
#endif

/// Settings, opened as a sheet from the dashboard's gear.
struct SettingsView: View {
    @Environment(Agent.self) private var agent
    @Environment(\.dismiss) private var dismiss
    @State private var newOwner = ""
    @State private var newReader = ""
    @State private var newRelay = ""
    @State private var agentNip05 = ""
    @State private var nip05Problem: String?

    var body: some View {
        @Bindable var agent = agent
        NavigationStack {
            Form {
                Section("Agent") {
                    LabeledContent("npub") {
                        Text(agent.npub).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    HStack {
                        TextField("NIP-05, e.g. name@example.com", text: $agentNip05)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .onSubmit(saveNip05)
                        Button("Save", action: saveNip05)
                            .disabled(agentNip05.trimmingCharacters(in: .whitespaces) == agent.settings.agentNip05)
                    }
                    if let nip05Problem {
                        Text(nip05Problem).font(.caption).foregroundStyle(.red)
                    }
                }

                Section {
                    if let home = agent.currentHome {
                        ValueRow("Name", home.name)
                        ValueRow("Home ID", home.id, copy: true)
                    } else {
                        Text("No Apple Home is visible.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Home")
                } footer: {
                    Text("Every device on your Apple ID shows the same Home ID for this Home. Owners, readers and the publish interval sync through iCloud, so set them on one device and edit them on any. Each device keeps its own agent npub.")
                }

                KeySection(title: "Owners", prompt: "Owner npub or NIP-05",
                           footer: "At least one. Readers serve this home's snapshots only to its owners.",
                           entries: $agent.settings.owners, text: $newOwner, add: agent.addOwner)

                KeySection(title: "Readers", prompt: "Reader npub or NIP-05", footer: nil,
                           entries: $agent.settings.readers, text: $newReader, add: agent.addReader)

                Section("Relays") {
                    ForEach(agent.settings.relays, id: \.self) { Text($0) }
                        .onDelete { agent.settings.relays.remove(atOffsets: $0) }
                    RelayEntry(text: $newRelay, add: agent.addRelay)
                }

                Section("Publishing") {
                    Stepper("Every \(agent.publishMinutes) min", value: $agent.publishMinutes, in: 1...60)
                }

                PublisherSection()

                LocationSection(precision: $agent.settings.locationPrecision)
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { EditButton() }
            }
            .onAppear { agentNip05 = agent.settings.agentNip05 }
        }
    }

    private func saveNip05() {
        do {
            try agent.setAgentNip05(agentNip05)
            agentNip05 = agent.settings.agentNip05
            nip05Problem = nil
        } catch {
            nip05Problem = error.localizedDescription
        }
    }
}

/// Which of the patron's devices publishes this Home. The others stand by.
private struct PublisherSection: View {
    @Environment(Agent.self) private var agent

    var body: some View {
        Section {
            if agent.currentHome == nil {
                Text("No Apple Home is visible.").foregroundStyle(.secondary)
            } else {
                Picker("Publishing device", selection: Binding(get: { agent.publisherID ?? "" },
                                                               set: { agent.choosePublisher($0) })) {
                    ForEach(agent.homeDevices) { device in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.id == ThisDevice.id ? "\(device.name) (this device)" : device.name)
                            Text("\(device.kind.label) · seen \(device.lastSeen.stamp)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(device.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if agent.isPublisher {
                    Label("Publishing from this device", systemImage: "dot.radiowaves.up.forward")
                } else {
                    Label("Standing by, publishing from \(agent.publisherName)", systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                    Button(agent.canTakeOver ? "Take over publishing" : "Publish from this device") {
                        agent.choosePublisher(ThisDevice.id)
                    }
                }
            }
            #if targetEnvironment(macCatalyst)
            Toggle(isOn: Binding(get: { agent.settings.keepMacAwake }, set: { agent.settings.keepMacAwake = $0 })) {
                HStack {
                    Text("Keep this Mac awake while publishing")
                    InfoTip("While this Mac publishes, it won't go to sleep when idle; the display can still sleep. Closing a MacBook's lid or choosing Apple menu › Sleep still puts it to sleep, and publishing stops until it wakes.")
                }
            }
            OpenAtLoginToggle()
            #endif
        } header: {
            Text("Publishing device")
        } footer: {
            Text("One device publishes this Home, chosen here on any device and shared through iCloud. A Mac is picked by default, since it keeps publishing in the background. If the publisher goes quiet, another device can take over.")
        }
    }
}

/// The Home's location, shared through iCloud, and how precisely snapshots carry it.
private struct LocationSection: View {
    @Environment(Agent.self) private var agent
    @Binding var precision: LocationPrecision

    var body: some View {
        Section {
            Picker("Share", selection: $precision) {
                Text("Off").tag(LocationPrecision.off)
                Text("City or region").tag(LocationPrecision.city)
                Text("Exact").tag(LocationPrecision.exact)
            }
            if let home = agent.homeLocation {
                ValueRow("Home location", home.place ?? String(format: "%.3f, %.3f", home.lat, home.lon))
                ValueRow("Set by", home.fromDevice)
            } else {
                Text("No Home location yet.").foregroundStyle(.secondary)
            }
            if Agent.canLocate {
                if agent.locator.denied {
                    Text("Location access is off for HomeData. Allow it in Settings › Privacy › Location Services.")
                        .font(.caption).foregroundStyle(.red)
                }
                Button("Set Home location to here") { agent.setHomeLocationHere() }
                    .disabled(agent.currentHome?.id == nil)
            }
        } header: {
            Text("Location")
        } footer: {
            Text("The Home's location, inside the encrypted snapshot, so only your readers and owners see it. An iPhone or iPad sets it once, and it stays until you tap Set Home location to here. Every device, the Mac included, reads it from iCloud. City or region rounds to about 10 km.")
        }
    }
}

#if targetEnvironment(macCatalyst)
/// A small (i) that shows a note in a popover, beside a setting's label.
private struct InfoTip: View {
    let text: String
    @State private var showing = false

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button { showing = true } label: { Image(systemName: "info.circle") }
            .buttonStyle(.borderless)
            .accessibilityLabel("About this setting")
            .popover(isPresented: $showing) {
                Text(text).font(.callout).padding().frame(idealWidth: 300)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

/// Opens HomeData when the patron logs in to this Mac, so its publishing
/// survives a restart.
private struct OpenAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { status != .notRegistered && status != .notFound }, set: setOpenAtLogin))
        if status == .requiresApproval {
            Button("Allow HomeData in Login Items") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let problem {
            Text(problem).font(.caption).foregroundStyle(.red)
        }
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
#endif

/// A list of keys (owners or readers) with an entry field that takes an npub,
/// a hex pubkey, or a NIP-05 alias.
private struct KeySection: View {
    let title: String
    let prompt: String
    let footer: String?
    @Binding var entries: [KeyEntry]
    @Binding var text: String
    let add: (String) async throws -> Void

    @State private var problem: String?
    @State private var resolving = false

    var body: some View {
        Section {
            ForEach(entries) { KeyRow(entry: $0) }
                .onDelete { entries.remove(atOffsets: $0) }
            VStack(alignment: .leading) {
                HStack {
                    TextField(prompt, text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(submit)
                    if resolving {
                        ProgressView()
                    } else {
                        Button("Add", action: submit).disabled(text.isEmpty)
                    }
                }
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
            }
        } header: {
            Text(title)
        } footer: {
            if let footer { Text(footer) }
        }
    }

    private func submit() {
        guard !text.isEmpty, !resolving else { return }
        resolving = true
        problem = nil
        Task {
            do {
                try await add(text)
                text = ""
            } catch {
                problem = error.localizedDescription
            }
            resolving = false
        }
    }
}

/// An alias prominently with its short npub beneath; otherwise the npub.
private struct KeyRow: View {
    let entry: KeyEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let alias = entry.alias {
                Text(alias)
                Text(entry.shortNpub).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            } else {
                Text(entry.npub).font(.footnote.monospaced()).textSelection(.enabled)
            }
        }
    }
}

private struct RelayEntry: View {
    @Binding var text: String
    let add: (String) throws -> Void
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("wss://relay.example", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") {
                    do {
                        try add(text)
                        text = ""
                        problem = nil
                    } catch {
                        problem = "Not a relay URL: \(text)"
                    }
                }
                .disabled(text.isEmpty)
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
