import Foundation
import HomeDataCore
import UIKit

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

/// What the owner sets in the app, kept in UserDefaults on this device. The
/// owners, readers, publish interval and location precision also sync
/// through iCloud (`synced`).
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
    /// Mac only: hold off idle system sleep while this Mac publishes. On this
    /// device only, since it is about this Mac.
    var keepMacAwake = true
    /// How precisely snapshots say where the agent runs.
    var locationPrecision = LocationPrecision.city

    private static let key = "settings"

    private enum CodingKeys: String, CodingKey {
        case owners, readers, relays, publishInterval, agentNip05, selection, keepMacAwake, locationPrecision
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
        keepMacAwake = try c.decodeIfPresent(Bool.self, forKey: .keepMacAwake) ?? defaults.keepMacAwake
        locationPrecision = try c.decodeIfPresent(LocationPrecision.self, forKey: .locationPrecision)
            ?? defaults.locationPrecision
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

extension Settings {
    /// The settings that sync across the patron's devices on one Apple ID, each
    /// under its own iCloud key so the last write to each one wins. A removed
    /// owner or reader stays removed everywhere, which a merged union would
    /// undo. Relays, the agent's NIP-05 and the sensor exclusions stay on the
    /// device: the exclusions are keyed by HomeKit ids that differ per device.
    static let synced = [
        SyncedSetting("owners", \.owners),
        SyncedSetting("readers", \.readers),
        SyncedSetting("publishInterval", \.publishInterval),
        SyncedSetting("locationPrecision", \.locationPrecision),
    ]
}

/// One setting that syncs through iCloud, as the JSON stored under its key.
struct SyncedSetting {
    let key: String
    /// The setting's JSON in `settings`.
    let encoded: (Settings) -> Data?
    /// `settings` with the setting taken from `data`, or `nil` when that
    /// changes nothing or `data` does not decode.
    let adopting: (Data, Settings) -> Settings?
    /// Whether `settings` still has the default, which a device must not push
    /// over what another device set.
    let isDefault: (Settings) -> Bool

    init<Value: Codable & Equatable>(_ key: String, _ keyPath: WritableKeyPath<Settings, Value>) {
        self.key = key
        encoded = { settings in
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try? encoder.encode(settings[keyPath: keyPath])
        }
        adopting = { data, settings in
            guard let value = try? JSONDecoder().decode(Value.self, from: data),
                  value != settings[keyPath: keyPath] else { return nil }
            var updated = settings
            updated[keyPath: keyPath] = value
            return updated
        }
        isDefault = { $0[keyPath: keyPath] == Settings()[keyPath: keyPath] }
    }
}

/// This install of the agent as it names itself to the patron's other devices
/// (SPEC.md, "One publisher per Home"). Its id is minted once and never synced.
@MainActor
enum ThisDevice {
    static let id: String = {
        let key = "agentDeviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    static var kind: AgentDeviceKind {
        #if targetEnvironment(macCatalyst)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    /// The device's name where the OS shares it, else "Mac", "iPad" or "iPhone".
    static var name: String {
        let name = UIDevice.current.name
        return name.isEmpty || name == UIDevice.current.model ? kind.label : name
    }
}

/// The patron's iCloud key-value storage: the synced settings, each Home's
/// HomeData id (SPEC.md, "Home id"), and which device publishes each Home
/// (SPEC.md, "One publisher per Home"). UserDefaults keeps the local
/// copy, so everything works offline and without iCloud. The agent's key is
/// never here: each device keeps its own agent identity.
@MainActor
final class CloudSync {
    /// Another device changed something; read it again.
    var onExternalChange: () -> Void = {}

    private let store = NSUbiquitousKeyValueStore.default
    private var homeIDs: HomeIDs
    private static let homeIDsKey = "homeIDs"
    /// Each device announces itself under its own key, so announcements never overwrite each other.
    private static let devicePrefix = "agentDevice."
    private static let publisherPrefix = "publisher."
    /// The publisher choices this device made, by home id, kept until another
    /// device's choice settles over them.
    private var ownChoices: [String: PublisherChoice] = [:]
    private static let homeLocationPrefix = "homeLocation."

    init() {
        homeIDs = UserDefaults.standard.data(forKey: Self.homeIDsKey)
            .flatMap { try? JSONDecoder().decode(HomeIDs.self, from: $0) } ?? HomeIDs()
        _ = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.externalChange() }
        }
        store.synchronize()
    }

    func data(_ key: String) -> Data? {
        store.data(forKey: key)
    }

    /// Stores `data` unless it is already there, so adopting a change never
    /// echoes it back.
    func set(_ data: Data?, _ key: String) {
        guard let data, data != store.data(forKey: key) else { return }
        store.set(data, forKey: key)
    }

    /// Every agent install that has announced itself, this one included.
    func agentDevices() -> [AgentDevice] {
        store.dictionaryRepresentation.compactMap { key, value in
            guard key.hasPrefix(Self.devicePrefix), let data = value as? Data else { return nil }
            return try? JSONDecoder().decode(AgentDevice.self, from: data)
        }
    }

    /// The Home's location as iCloud has it; nil while none is set.
    func homeLocation(home id: String) -> HomeLocation? {
        store.data(forKey: Self.homeLocationPrefix + id).flatMap { data in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode(HomeLocation.self, from: data)
        }
    }

    /// Shares the Home's location. The later capture wins if both sides exist.
    func setHomeLocation(_ location: HomeLocation, home id: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        set(try? encoder.encode(location), Self.homeLocationPrefix + id)
    }

    func announce(_ device: AgentDevice) {
        set(Self.encoded(device), Self.devicePrefix + device.id)
    }

    /// The patron's choice of publisher for a Home; `nil` while none was made.
    func publisherChoice(home id: String) -> PublisherChoice? {
        store.data(forKey: Self.publisherPrefix + id).flatMap { try? JSONDecoder().decode(PublisherChoice.self, from: $0) }
    }

    func choose(_ choice: PublisherChoice, home id: String) {
        ownChoices[id] = choice
        set(Self.encoded(choice), Self.publisherPrefix + id)
    }

    /// When another device's choice arrives for a Home this device also chose
    /// for, both settle on `PublisherChoice.settle`: this device writes its
    /// own back if it wins, and lets it go if it loses.
    private func settleChoices() {
        for (id, mine) in ownChoices {
            if PublisherChoice.settle(mine, publisherChoice(home: id)) == mine {
                set(Self.encoded(mine), Self.publisherPrefix + id)
            } else {
                ownChoices[id] = nil
            }
        }
    }

    private static func encoded(_ value: some Encodable) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }

    /// The Home with its HomeData id, minting and sharing one the first time
    /// any of the patron's devices sees the Home.
    func home(named name: String, homeKitID: String) -> HomeRef {
        let before = knownIDs(forHomeNamed: name, homeKitID: homeKitID)
        homeIDs.adopt(remoteHomeIDs)
        let id = homeIDs.id(forHomeNamed: name, homeKitID: homeKitID)
        saveHomeIDs()
        carryOver(from: before.union(knownIDs(forHomeNamed: name, homeKitID: homeKitID)).subtracting([id]), to: id)
        return HomeRef(id: id, name: name)
    }

    /// Every id this device or iCloud holds for the Home, before or after settling.
    private func knownIDs(forHomeNamed name: String, homeKitID: String) -> Set<String> {
        var ids = Set(homeIDs.supersededIDs(forHomeNamed: name, homeKitID: homeKitID, canonical: ""))
        ids.formUnion(HomeIDs(shared: remoteHomeIDs).sharedIDs(matching: name))
        return ids
    }

    /// When this Home's id settles on another one, the location and the
    /// publisher choice stored under an earlier id move to it, unless the
    /// settled id already has a later one.
    private func carryOver(from earlier: Set<String>, to id: String) {
        for old in earlier.sorted() {
            if let location = homeLocation(home: old) {
                let merged = HomeLocationSync.merge(location, homeLocation(home: id))
                if let merged, merged != homeLocation(home: id) { setHomeLocation(merged, home: id) }
            }
            if let choice = publisherChoice(home: old) {
                let settled = PublisherChoice.settle(choice, publisherChoice(home: id))
                if let settled, settled != publisherChoice(home: id) {
                    set(Self.encoded(settled), Self.publisherPrefix + id)
                }
            }
        }
    }

    private var remoteHomeIDs: [String: String] {
        store.dictionary(forKey: Self.homeIDsKey) as? [String: String] ?? [:]
    }

    /// Saves locally, and shares when this device knows something iCloud does
    /// not: a new Home, or a smaller id that wins a simultaneous mint.
    private func saveHomeIDs() {
        UserDefaults.standard.set(try? JSONEncoder().encode(homeIDs), forKey: Self.homeIDsKey)
        if homeIDs.shared != remoteHomeIDs { store.set(homeIDs.shared, forKey: Self.homeIDsKey) }
    }

    private func externalChange() {
        homeIDs.adopt(remoteHomeIDs)
        saveHomeIDs()
        settleChoices()
        onExternalChange()
    }
}
