import HomeDataCore
import SwiftUI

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
