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
    private(set) var devices: [Device] = []
    private(set) var problem: String?

    var settings = Settings.load() {
        didSet {
            settings.save()
            if settings.relays != oldValue.relays { restart() }
        }
    }

    var publishMinutes: Int {
        get { Int(settings.publishInterval / 60) }
        set { settings.publishInterval = TimeInterval(newValue) * 60 }
    }

    private let home = HomeReader()
    private var keys: Keys?
    private var link: RelayLink?
    private var running: Task<Void, Never>?
    private var pendingWakes: [String] = []
    private var publishing = false

    init() {
        do {
            let keys = try AgentKey.loadOrCreate()
            self.keys = keys
            npub = try keys.publicKey().toBech32()
        } catch {
            problem = "The agent's key could not be loaded from the Keychain: \(error)"
        }
        home.onHomesChange = { [weak self] in self?.restart() }
    }

    func addOwner(_ text: String) throws {
        let npub = try Self.npub(text)
        if !settings.owners.contains(npub) { settings.owners.append(npub) }
    }

    func addReader(_ text: String) throws {
        let npub = try Self.npub(text)
        if !settings.readers.contains(npub) { settings.readers.append(npub) }
    }

    private static func npub(_ text: String) throws -> String {
        try PublicKey.parse(publicKey: text.trimmingCharacters(in: .whitespaces)).toBech32()
    }

    func addRelay(_ text: String) throws {
        let relay = text.trimmingCharacters(in: .whitespaces)
        _ = try RelayUrl.parse(url: relay)
        if !settings.relays.contains(relay) { settings.relays.append(relay) }
    }

    private var readerKeys: [PublicKey] { Self.keys(settings.readers) }

    private static func keys(_ npubs: [String]) -> [PublicKey] {
        npubs.compactMap { try? PublicKey.parse(publicKey: $0) }
    }

    private func restart() {
        running?.cancel()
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
            guard let snapshot = await home.snapshot(owners: owners) else { return }
            let answering = pendingWakes
            pendingWakes = []
            devices = snapshot.devices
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
