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
/// Names are matched by `HomeName.key`, so a curly and a straight apostrophe
/// in the same Home's name still find the same id.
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
    /// id wins, so every device settles on the same one. Names that differ
    /// only in case, spacing or apostrophe style are the same Home.
    public mutating func adopt(_ remote: [String: String]) {
        shared.merge(remote) { Swift.min($0, $1) }
        settleSpellings()
    }

    /// The id for a Home: the smallest shared one for its name (any spelling),
    /// else the one this device gave it under an earlier name, else a new one.
    /// Every spelling of the name then carries that id.
    public mutating func id(forHomeNamed name: String, homeKitID: String,
                            mint: () -> String = { UUID().uuidString.lowercased() }) -> String {
        settleSpellings()
        let matching = sharedIDs(matching: name)
        let id = (matching + [local[homeKitID]].compactMap { $0 }).min() ?? mint()
        shared[name] = id
        for spelling in shared.keys where HomeName.key(spelling) == HomeName.key(name) {
            shared[spelling] = id
        }
        local[homeKitID] = id
        return id
    }

    /// Every id the shared map holds for this Home's name, in any spelling.
    public func sharedIDs(matching name: String) -> [String] {
        let key = HomeName.key(name)
        return shared.filter { HomeName.key($0.key) == key }.map(\.value)
    }

    /// Ids this device or iCloud gave this Home that are not `canonical`:
    /// the ones a location or a publisher choice may still be stored under.
    public func supersededIDs(forHomeNamed name: String, homeKitID: String, canonical: String) -> [String] {
        var ids = Set(sharedIDs(matching: name))
        if let mine = local[homeKitID] { ids.insert(mine) }
        ids.remove(canonical)
        return ids.sorted()
    }

    /// Gives every spelling of one Home's name the smallest id among them,
    /// and moves this device's own record of a losing id to the winner.
    private mutating func settleSpellings() {
        var smallest: [String: String] = [:]
        for (name, id) in shared {
            let key = HomeName.key(name)
            smallest[key] = smallest[key].map { Swift.min($0, id) } ?? id
        }
        var winners: [String: String] = [:]
        for (name, id) in shared {
            if let winner = smallest[HomeName.key(name)], winner != id {
                winners[id] = winner
                shared[name] = winner
            }
        }
        for (homeKitID, id) in local {
            if let winner = winners[id] { local[homeKitID] = winner }
        }
    }
}

/// How Home names are matched across devices.
public enum HomeName {
    /// The apostrophes a keyboard or Apple Home may put in a name.
    static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{2018}", "\u{02BC}", "\u{FF07}", "\u{2032}", "\u{00B4}", "\u{0060}"]

    /// A Home's name as it is matched: compatibility-normalized, trimmed,
    /// inner whitespace collapsed, case-folded, and every apostrophe written
    /// as the straight one. "Nadie And Lonnie\u{2019}s Home" and
    /// "nadie and lonnie's home" give the same key.
    public static func key(_ name: String) -> String {
        let normalized = name.precomposedStringWithCompatibilityMapping
        let straight = String(normalized.map { apostrophes.contains($0) ? "'" : $0 })
        let words = straight.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return words.joined(separator: " ").lowercased()
    }
}
