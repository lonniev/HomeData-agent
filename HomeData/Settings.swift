import Foundation
import HomeDataCore

/// A pubkey the owner entered: kept as its npub, with the NIP-05 alias it was
/// entered as, if any, for display. The npub is what signing and the
/// allowlist use; the alias is only a label.
struct KeyEntry: Codable, Equatable, Hashable, Identifiable {
    var npub: String
    var alias: String?

    var id: String { npub }

    /// `npub144p…6qjfe`, for showing under an alias or where space is short.
    var shortNpub: String { Self.shorten(npub) }

    static func shorten(_ npub: String) -> String {
        npub.count > 20 ? "\(npub.prefix(10))…\(npub.suffix(6))" : npub
    }
}

/// What the owner sets in the app, kept in UserDefaults on this device.
struct Settings: Codable, Equatable {
    /// Owners, at least one: every snapshot names them.
    var owners: [KeyEntry] = []
    /// Readers: every snapshot is wrapped once for each.
    var readers: [KeyEntry] = []
    /// The first three relays of dpyc-community's relays.json.
    var relays = ["wss://relay.tollbooth-dpyc.org", "wss://relay.primal.net", "wss://offchain.pub"]
    var publishInterval = HomeDataSpec.defaultPublishInterval
    /// The agent's own NIP-05 identifier, published in its kind 0 profile. Empty: none.
    var agentNip05 = ""
    /// Sensors the homeowner leaves out of snapshots.
    var selection = DeviceSelection()

    private static let key = "settings"

    private enum CodingKeys: String, CodingKey {
        case owners, readers, relays, publishInterval, agentNip05, selection
    }

    init() {}

    /// Settings saved before NIP-05 aliases kept owners and readers as plain
    /// npub strings; those still load, with no alias. Missing newer fields
    /// take their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owners = try Self.entries(c, .owners)
        readers = try Self.entries(c, .readers)
        let defaults = Settings()
        relays = try c.decodeIfPresent([String].self, forKey: .relays) ?? defaults.relays
        publishInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .publishInterval) ?? defaults.publishInterval
        agentNip05 = try c.decodeIfPresent(String.self, forKey: .agentNip05) ?? ""
        selection = try c.decodeIfPresent(DeviceSelection.self, forKey: .selection) ?? DeviceSelection()
    }

    private static func entries(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> [KeyEntry] {
        guard c.contains(key) else { return [] }
        if let npubs = try? c.decode([String].self, forKey: key) { return npubs.map { KeyEntry(npub: $0) } }
        return try c.decode([KeyEntry].self, forKey: key)
    }

    static func load() -> Settings {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
