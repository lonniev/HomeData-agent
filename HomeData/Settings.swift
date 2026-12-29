import Foundation
import HomeDataCore

/// What the owner sets in the app, kept in UserDefaults on this device.
struct Settings: Codable, Equatable {
    /// Owner npubs, at least one: every snapshot names them.
    var owners: [String] = []
    /// Reader npubs: every snapshot is wrapped once for each.
    var readers: [String] = []
    /// The first three relays of dpyc-community's relays.json.
    var relays = ["wss://relay.tollbooth-dpyc.org", "wss://relay.primal.net", "wss://offchain.pub"]
    var publishInterval = HomeDataSpec.defaultPublishInterval

    private static let key = "settings"

    static func load() -> Settings {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
