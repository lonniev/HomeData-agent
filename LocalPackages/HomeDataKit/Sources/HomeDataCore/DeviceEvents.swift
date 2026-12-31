import Foundation

/// One kind 4360 rumor's tags and content, ready to seal and wrap.
public struct DeviceEvent: Equatable, Sendable {
    public let tags: [[String]]
    public let content: String
}

public enum DeviceEventsError: Error, Equatable {
    /// One device is too big for a wrap, so it cannot be published.
    case deviceTooLarge(deviceID: String)
}

/// The content of one device's kind 4360 rumor (SPEC.md, "Snapshot"): the
/// snapshot's own fields with a single `device` in place of `devices`.
/// `device` is absent only when the home has no included devices, so the
/// home, its owners and a wake's answer are still published.
public struct DeviceEventContent: Codable, Equatable, Sendable {
    public var v: Int
    public var snapshotID: String
    public var takenAt: Date
    public var home: HomeRef
    public var owners: [String]
    public var readers: [String]
    public var agent: AgentInfo
    public var agentLocation: AgentLocation?
    public var homeLocation: AgentLocation?
    public var device: Device?

    public init(snapshot: Snapshot, device: Device?) {
        v = snapshot.v
        snapshotID = snapshot.snapshotID
        takenAt = snapshot.takenAt
        home = snapshot.home
        owners = snapshot.owners
        readers = snapshot.readers
        agent = snapshot.agent
        agentLocation = snapshot.agentLocation
        homeLocation = snapshot.homeLocation
        self.device = device
    }

    enum CodingKeys: String, CodingKey {
        case v, home, owners, readers, agent, device
        case snapshotID = "snapshot_id"
        case takenAt = "taken_at"
        case agentLocation = "agent_location"
        case homeLocation = "home_location"
    }
}

/// Publishes each device as its own rumor (SPEC.md, "Snapshot").
///
/// A whole home in one wrap grew past what every relay keeps, so each device
/// goes out on its own, small enough for any relay. All of one snapshot's
/// events share its `snapshot_id` and `taken_at`.
public enum DeviceEvents {
    public static func events(for snapshot: Snapshot, answering wakeIDs: [String]) throws -> [DeviceEvent] {
        let tags = HomeDataSpec.snapshotTags(answering: wakeIDs)
        let devices: [Device?] = snapshot.devices.isEmpty ? [nil] : snapshot.devices
        return try devices.map { device in
            let content = try encode(DeviceEventContent(snapshot: snapshot, device: device))
            if NIP44.sealBytes(rumorBytes: try rumorBytes(content: content, tags: tags)) > NIP44.maxPlaintextBytes {
                throw DeviceEventsError.deviceTooLarge(deviceID: device?.deviceID ?? "")
            }
            return DeviceEvent(tags: tags, content: content)
        }
    }

    static func encode(_ event: DeviceEventContent) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(event), as: UTF8.self)
    }

    public static func decode(_ json: String) throws -> DeviceEventContent {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DeviceEventContent.self, from: Data(json.utf8))
    }

    /// The rumor's serialized size, with its content escaped as a JSON string.
    static func rumorBytes(content: String, tags: [[String]]) throws -> Int {
        let encoder = JSONEncoder()
        return try encoder.encode(content).count + encoder.encode(tags).count + NIP44.rumorEnvelopeBytes
    }
}

/// NIP-44 v2 sizes. Pure arithmetic from the NIP; no cryptography here.
enum NIP44 {
    static let maxPlaintextBytes = 65_535
    /// A bound on a rumor's fields besides tags and content: id and pubkey (64 hex
    /// each), created_at, kind and the JSON keys.
    static let rumorEnvelopeBytes = 256
    /// A bound on a seal's fields besides its content: id, pubkey, sig (128 hex),
    /// created_at, kind, empty tags and the JSON keys.
    static let sealEnvelopeBytes = 512

    /// `calc_padded_len` from NIP-44.
    static func paddedLength(_ unpadded: Int) -> Int {
        guard unpadded > 32 else { return 32 }
        let nextPower = 1 << (Int.bitWidth - (unpadded - 1).leadingZeroBitCount)
        let chunk = nextPower <= 256 ? 32 : nextPower / 8
        return chunk * ((unpadded - 1) / chunk + 1)
    }

    /// The base64 payload length for a plaintext: version (1), nonce (32),
    /// length prefix (2) and padded plaintext, then the MAC (32).
    static func payloadLength(plaintextBytes: Int) -> Int {
        let raw = 1 + 32 + 2 + paddedLength(plaintextBytes) + 32
        return 4 * ((raw + 2) / 3)
    }

    /// The serialized seal that carries a rumor of this size.
    static func sealBytes(rumorBytes: Int) -> Int {
        sealEnvelopeBytes + payloadLength(plaintextBytes: rumorBytes)
    }
}
