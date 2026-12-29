import Foundation

/// The kind of device an agent runs on. Auto-election prefers a Mac, which
/// keeps publishing in the background; iPadOS and iOS suspend the app.
public enum AgentDeviceKind: String, Codable, Sendable {
    case mac, iPad, iPhone

    /// "Mac", "iPad" or "iPhone".
    public var label: String {
        switch self {
        case .mac: "Mac"
        case .iPad: "iPad"
        case .iPhone: "iPhone"
        }
    }
}

/// One install of the agent as it announces itself to the patron's other
/// devices through iCloud (SPEC.md, "One publisher per Home").
public struct AgentDevice: Codable, Equatable, Sendable, Identifiable {
    /// A uuid minted once on the device and kept there. Not the agent npub.
    public var id: String
    public var name: String
    public var kind: AgentDeviceKind
    /// The HomeData home ids this device can see.
    public var homeIDs: [String]
    public var lastSeen: Date

    public init(id: String, name: String, kind: AgentDeviceKind, homeIDs: [String], lastSeen: Date) {
        self.id = id
        self.name = name
        self.kind = kind
        self.homeIDs = homeIDs
        self.lastSeen = lastSeen
    }
}

/// A patron's explicit pick of the device that publishes a Home.
public struct PublisherChoice: Codable, Equatable, Sendable {
    public var deviceID: String
    public var chosenAt: Date

    public init(deviceID: String, chosenAt: Date) {
        self.deviceID = deviceID
        self.chosenAt = chosenAt
    }

    /// The choice every device settles on when two were made at once: the
    /// later one, and on a tie the smaller device id.
    public static func settle(_ a: PublisherChoice?, _ b: PublisherChoice?) -> PublisherChoice? {
        guard let a, let b else { return a ?? b }
        if a.chosenAt != b.chosenAt { return a.chosenAt > b.chosenAt ? a : b }
        return a.deviceID <= b.deviceID ? a : b
    }
}

/// How far a Mac running the agent holds off sleep (SPEC.md, "One publisher
/// per Home"). A sleeping Mac runs no apps, so a publishing Mac keeps itself
/// awake unless the patron turned that off.
public enum MacWakefulness: Equatable, Sendable {
    /// Standing by: nothing is held.
    case off
    /// App Nap is held off, but the Mac may still sleep when idle.
    case appAwake
    /// Idle system sleep is held off too. The display may still sleep.
    case systemAwake

    public static func of(publishing: Bool, keepAwake: Bool) -> MacWakefulness {
        guard publishing else { return .off }
        return keepAwake ? .systemAwake : .appAwake
    }
}

/// Which device publishes a Home. Pure, so every device that knows the same
/// announcements and choice elects the same publisher.
public enum PublisherElection {
    /// A publisher silent this long may be taken over by hand: three publish
    /// intervals, but never under 15 minutes, since iCloud can take minutes
    /// to deliver an announcement.
    public static func staleAfter(publishInterval: TimeInterval) -> TimeInterval {
        max(3 * publishInterval, 15 * 60)
    }

    /// The id of the device that publishes `homeID`: the patron's choice if
    /// there is one, else the Mac with the smallest id among the devices that
    /// see the Home, else the device with the smallest id. `nil` when no
    /// device has announced the Home. Staleness never moves it on its own.
    public static func publisher(ofHome homeID: String, devices: [AgentDevice], choice: PublisherChoice?) -> String? {
        if let choice { return choice.deviceID }
        return devices
            .filter { $0.homeIDs.contains(homeID) }
            .min { ($0.kind == .mac ? 0 : 1, $0.id) < ($1.kind == .mac ? 0 : 1, $1.id) }?
            .id
    }

    /// Whether the device `deviceID` may offer "Take over publishing": the
    /// elected publisher is another device that has not announced within
    /// `staleAfter`, or one that never announced at all.
    public static func canTakeOver(from publisherID: String?, by deviceID: String, devices: [AgentDevice],
                                   now: Date, publishInterval: TimeInterval) -> Bool {
        guard let publisherID, publisherID != deviceID else { return false }
        guard let publisher = devices.first(where: { $0.id == publisherID }) else { return true }
        return now.timeIntervalSince(publisher.lastSeen) > staleAfter(publishInterval: publishInterval)
    }
}
