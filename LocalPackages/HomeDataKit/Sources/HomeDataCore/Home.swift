import Foundation

/// A snapshot's `home` (SPEC.md, "Content"): the HomeKit Home that provides
/// the devices, not the device the agent runs on.
public struct HomeRef: Codable, Equatable, Sendable {
    /// The HomeData home id (SPEC.md, "Home id"), the same from every agent on
    /// one Apple ID. `nil` only when decoding a snapshot from an earlier agent
    /// that sent `home` as the bare name.
    public var id: String?
    /// `HMHome.name`.
    public var name: String

    public init(id: String?, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case id, name
    }

    /// Earlier agents sent `home` as the Home's name alone. That still
    /// decodes, with no id.
    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self.init(id: nil, name: name)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
    }
}

/// The HomeData home id of each HomeKit Home (SPEC.md, "Home id").
///
/// `HMHome.uniqueIdentifier` differs on each device, so it cannot name a Home
/// across a patron's devices. The first device to see a Home mints a uuid4
/// and shares it through iCloud keyed by the Home's name, which Apple Home
/// syncs to every device of the Apple ID; every other device adopts it.
public struct HomeIDs: Codable, Equatable, Sendable {
    /// Home name → home id. Synced through iCloud.
    public private(set) var shared: [String: String]
    /// `HMHome.uniqueIdentifier` → home id. Kept on this device only, since
    /// that identifier is per device. It carries a Home's id across a rename.
    public private(set) var local: [String: String]

    public init(shared: [String: String] = [:], local: [String: String] = [:]) {
        self.shared = shared
        self.local = local
    }

    /// Takes in what the patron's other devices shared. When two devices
    /// minted an id for the same Home at once, the lexicographically smallest
    /// id wins, so every device settles on the same one.
    public mutating func adopt(_ remote: [String: String]) {
        shared.merge(remote) { Swift.min($0, $1) }
    }

    /// The id for a Home: the shared one for its name, else the one this
    /// device gave it under an earlier name, else a new one.
    public mutating func id(forHomeNamed name: String, homeKitID: String,
                            mint: () -> String = { UUID().uuidString.lowercased() }) -> String {
        let id = shared[name] ?? local[homeKitID] ?? mint()
        shared[name] = id
        local[homeKitID] = id
        return id
    }
}
