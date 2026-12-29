import Foundation
import HomeDataCore
import HomeDataNostr
import NostrSDK
import Observation

/// Runs the agent: publishes a snapshot every interval and on each accepted
/// wake, to the configured relays only.
@MainActor @Observable
final class Agent {
    private(set) var npub = ""
    private(set) var lastPublished: Date?
    private(set) var nextPublish: Date?
    /// Every device in the home as of the last snapshot, excluded ones included,
    /// so the dashboard can show and toggle them.
    private(set) var devices: [PlacedDevice] = []
    private(set) var relays: [RelayHealth] = []
    private(set) var problem: String?
    /// The Home being published, with its HomeData id; `nil` when none is visible.
    private(set) var currentHome: HomeRef?

    var settings = Settings.load() {
        didSet {
            settings.save()
            for setting in Settings.synced where setting.encoded(settings) != setting.encoded(oldValue) {
                cloud.set(setting.encoded(settings), setting.key)
            }
            if settings.relays != oldValue.relays {
                restart()
                publishProfile()
            } else if settings.agentNip05 != oldValue.agentNip05 {
                publishProfile()
            }
        }
    }

    var publishMinutes: Int {
        get { Int(settings.publishInterval / 60) }
        set { settings.publishInterval = TimeInterval(newValue) * 60 }
    }

    private let home = HomeReader()
    private let cloud = CloudSync()
    private var keys: Keys?
    private var link: RelayLink?
    private var running: Task<Void, Never>?
    private var profileTask: Task<Void, Never>?
    private var pendingWakes: [String] = []
    private var publishing = false

    private static let resolver = KeyResolver { text in
        try? PublicKey.parse(publicKey: text).toHex()
    }

    init() {
        do {
            let keys = try AgentKey.loadOrCreate()
            self.keys = keys
            npub = try keys.publicKey().toBech32()
        } catch {
            problem = "The agent's key could not be loaded from the Keychain: \(error)"
        }
        home.onHomesChange = { [weak self] in self?.restart() }
        cloud.onExternalChange = { [weak self] in self?.adoptCloud() }
        publishProfile()
        Task { adoptCloud() }
    }

    /// Takes in the synced settings another device changed, and pushes this
    /// device's own where iCloud has none yet (the first launch after an
    /// update). A default is never pushed, so a new device cannot blank out
    /// what the others set before iCloud has delivered it.
    private func adoptCloud() {
        for setting in Settings.synced {
            if let data = cloud.data(setting.key) {
                if let updated = setting.adopting(data, settings) { settings = updated }
            } else if !setting.isDefault(settings) {
                cloud.set(setting.encoded(settings), setting.key)
            }
        }
        refreshHome()
    }

    private func refreshHome() {
        currentHome = home.homeIdentity.map { cloud.home(named: $0.name, homeKitID: $0.homeKitID) }
    }

    /// Adds an owner given as an npub, a hex pubkey, or a NIP-05 alias.
    func addOwner(_ text: String) async throws {
        try await add(text, to: \.owners)
    }

    /// Adds a reader given as an npub, a hex pubkey, or a NIP-05 alias.
    func addReader(_ text: String) async throws {
        try await add(text, to: \.readers)
    }

    private func add(_ text: String, to list: WritableKeyPath<Settings, [KeyEntry]>) async throws {
        let resolved = try await Self.resolver.resolve(text)
        let entry = KeyEntry(npub: try PublicKey.parse(publicKey: resolved.hex).toBech32(), alias: resolved.alias)
        if let index = settings[keyPath: list].firstIndex(where: { $0.npub == entry.npub }) {
            if entry.alias != nil { settings[keyPath: list][index].alias = entry.alias }
        } else {
            settings[keyPath: list].append(entry)
        }
    }

    /// Sets the agent's own NIP-05 identifier, or clears it when `text` is empty.
    /// Only the form is checked; the domain decides whether it points here.
    func setAgentNip05(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            settings.agentNip05 = ""
        } else if let identifier = Nip05Identifier.parse(trimmed) {
            settings.agentNip05 = identifier.display
        } else {
            throw KeyLookupError.malformed(trimmed)
        }
    }

    func addRelay(_ text: String) throws {
        let relay = text.trimmingCharacters(in: .whitespaces)
        _ = try RelayUrl.parse(url: relay)
        if !settings.relays.contains(relay) { settings.relays.append(relay) }
    }

    func setDevice(_ deviceID: String, included: Bool) {
        settings.selection.setDevice(deviceID, included: included)
    }

    func setRoom(_ roomID: String, included: Bool) {
        settings.selection.setRoom(roomID, included: included)
    }

    /// A device's identity as HomeKit exposes it, for its detail sheet.
    func identity(of deviceID: String) async -> DeviceIdentity? {
        await home.identity(of: deviceID)
    }

    /// The homeowner's local On/Off toggle. Publishes nothing.
    func setPower(_ on: Bool, of deviceID: String) async throws(ControlFailure) -> Bool? {
        try await home.setPower(on, of: deviceID)
    }

    /// The homeowner's local Identify button. Publishes nothing.
    func identify(_ deviceID: String) async throws(ControlFailure) {
        try await home.identify(deviceID)
    }

    /// Reads each relay's connection state for the dashboard.
    func refreshRelays() async {
        relays = await link?.health() ?? settings.relays.map { RelayHealth(url: $0, connected: false) }
    }

    private var readerKeys: [PublicKey] { Self.keys(settings.readers) }

    private static func keys(_ entries: [KeyEntry]) -> [PublicKey] {
        entries.compactMap { try? PublicKey.parse(publicKey: $0.npub) }
    }

    /// Publishes the agent's kind 0 profile once, on its own short connection:
    /// at startup, and when its NIP-05 or the relays change. Never on a publish tick.
    private func publishProfile() {
        guard let keys else { return }
        profileTask?.cancel()
        let relays = settings.relays
        let nip05 = settings.agentNip05
        profileTask = Task {
            guard let link = try? await RelayLink(relays: relays) else { return }
            if !Task.isCancelled, let profile = try? HomeDataEvents.profile(nip05: nip05, agent: keys) {
                try? await link.publish([profile])
            }
            await link.close()
        }
    }

    private func restart() {
        running?.cancel()
        nextPublish = nil
        refreshHome()
        guard let keys else { return }
        guard home.hasHome else {
            problem = "No Apple Home is visible. Allow HomeData in Settings › Privacy › HomeKit."
            return
        }
        running = Task { await run(keys) }
    }

    private func run(_ keys: Keys) async {
        var listener: Task<Void, Never>?
        var ownLink: RelayLink?
        do {
            let link = try await RelayLink(relays: settings.relays)
            ownLink = link
            self.link = link
            try await link.publish([HomeDataEvents.relayList(settings.relays, agent: keys)])
            let wraps = try await link.giftWraps(to: keys.publicKey())
            listener = Task { for await wrap in wraps { receive(wrap, keys) } }
            while true {
                await publish(keys)
                nextPublish = Date().addingTimeInterval(settings.publishInterval)
                try await Task.sleep(for: .seconds(settings.publishInterval))
            }
        } catch is CancellationError {
        } catch {
            problem = "Relays: \(error)"
        }
        listener?.cancel()
        await ownLink?.close()
    }

    private func receive(_ wrap: Event, _ keys: Keys) {
        let allowlist = Set(readerKeys.map { $0.toHex() })
        guard let wake = HomeDataEvents.wake(in: wrap, agent: keys),
              wake.isAccepted(allowlist: allowlist, now: Date()) else { return }
        pendingWakes.append(wake.id)
        Task { await publish(keys) }
    }

    /// One snapshot at a time. Wakes that arrive while it is being read are
    /// answered by it; wakes that arrive while it is being sent get the next one.
    private func publish(_ keys: Keys) async {
        guard !publishing, let link else { return }
        publishing = true
        defer { publishing = false }
        repeat {
            let owners = Self.keys(settings.owners).map { $0.toHex() }
            guard !owners.isEmpty else {
                problem = "Add the home's owner npub before anything is published."
                return
            }
            refreshHome()
            guard let currentHome, let (read, placed) = await home.snapshot(of: currentHome, owners: owners) else { return }
            var snapshot = read
            let answering = pendingWakes
            pendingWakes = []
            devices = placed
            snapshot.devices = settings.selection.included(placed)
            let readers = readerKeys
            guard !readers.isEmpty else { continue }
            do {
                try await link.publish(HomeDataEvents.snapshotWraps(snapshot, answering: answering,
                                                                     readers: readers, agent: keys))
                lastPublished = snapshot.takenAt
                problem = nil
            } catch {
                problem = "Publishing: \(error)"
            }
        } while !pendingWakes.isEmpty
    }
}
