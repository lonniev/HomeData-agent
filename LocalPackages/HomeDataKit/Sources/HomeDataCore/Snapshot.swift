import Foundation

/// The content of a kind 4360 rumor (SPEC.md, "Snapshot").
///
/// Optional fields encode as JSON `null` rather than being left out, because
/// the spec types them `… | null`. The one exception is `agent_location`,
/// which is absent when the owner does not share it.
public struct Snapshot: Codable, Equatable, Sendable {
    public var v: Int
    public var snapshotID: String
    public var takenAt: Date
    public var home: HomeRef
    /// Hex pubkeys of the home's owners, at least one. Readers that serve
    /// snapshots to others serve them only to these.
    public var owners: [String]
    /// Hex pubkeys of the readers the owners allow, as synced through iCloud.
    /// A reader that serves snapshots to others may gate on these too.
    public var readers: [String]
    public var agent: AgentInfo
    /// Where the agent runs, as the owner chose to share it. Left out of the
    /// JSON entirely when not shared, so older readers see nothing new.
    public var agentLocation: AgentLocation?
    /// The Home's location, the same value as agent_location, under the new
    /// name (SPEC.md, "Home location"). Left out when not shared.
    public var homeLocation: AgentLocation?
    public var devices: [Device]

    public init(snapshotID: String = UUID().uuidString.lowercased(), takenAt: Date, home: HomeRef, owners: [String],
                readers: [String] = [], agent: AgentInfo, agentLocation: AgentLocation? = nil,
                homeLocation: AgentLocation? = nil, devices: [Device]) {
        self.v = HomeDataSpec.version
        self.snapshotID = snapshotID
        self.takenAt = takenAt
        self.home = home
        self.owners = owners
        self.readers = readers
        self.agent = agent
        self.agentLocation = agentLocation
        self.homeLocation = homeLocation
        self.devices = devices
    }

    enum CodingKeys: String, CodingKey {
        case v, home, owners, readers, agent, devices
        case snapshotID = "snapshot_id"
        case takenAt = "taken_at"
        case agentLocation = "agent_location"
        case homeLocation = "home_location"
    }
}

public struct AgentInfo: Codable, Equatable, Sendable {
    public var version: String
    /// `macCatalyst` or `iPadOS`.
    public var platform: String

    public init(version: String, platform: String) {
        self.version = version
        self.platform = platform
    }
}

/// One HomeKit accessory.
public struct Device: Codable, Equatable, Sendable {
    public var deviceID: String
    public var accessory: String
    public var room: String
    public var manufacturer: String?
    public var model: String?
    public var category: String
    public var reachable: Bool
    public var battery: Battery?
    public var readings: [Reading]

    public init(deviceID: String, accessory: String, room: String, manufacturer: String?, model: String?,
                category: String, reachable: Bool, battery: Battery?, readings: [Reading]) {
        self.deviceID = deviceID
        self.accessory = accessory
        self.room = room
        self.manufacturer = manufacturer
        self.model = model
        self.category = category
        self.reachable = reachable
        self.battery = battery
        self.readings = readings
    }

    enum CodingKeys: String, CodingKey {
        case accessory, room, manufacturer, model, category, reachable, battery, readings
        case deviceID = "device_id"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(accessory, forKey: .accessory)
        try c.encode(room, forKey: .room)
        try c.encode(manufacturer, forKey: .manufacturer)
        try c.encode(model, forKey: .model)
        try c.encode(category, forKey: .category)
        try c.encode(reachable, forKey: .reachable)
        try c.encode(battery, forKey: .battery)
        try c.encode(readings, forKey: .readings)
    }
}

extension Device {
    /// The device as sent when none of its reads answered by the deadline:
    /// unreachable, with no battery and no readings, since nothing was heard
    /// from it this time (SPEC.md, "Reads").
    public var unanswered: Device {
        var device = self
        device.reachable = false
        device.battery = nil
        device.readings = []
        return device
    }
}

/// The accessory's Battery service.
public struct Battery: Codable, Equatable, Sendable {
    public var level: Int?
    public var low: Bool
    public var charging: Bool?

    public init(level: Int?, low: Bool, charging: Bool?) {
        self.level = level
        self.low = low
        self.charging = charging
    }

    /// From the Battery service's HAP values: Status Low Battery (1 = low) and
    /// Charging State (0 not charging, 1 charging, 2 not chargeable).
    public init(level: Int?, statusLowBattery: Int?, chargingState: Int?) {
        self.init(level: level,
                  low: statusLowBattery == 1,
                  charging: chargingState.flatMap { [0: false, 1: true][$0] })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(level, forKey: .level)
        try c.encode(low, forKey: .low)
        try c.encode(charging, forKey: .charging)
    }
}

/// One readable HomeKit characteristic, kept generic: no table of types.
public struct Reading: Codable, Equatable, Sendable {
    public var service: String
    public var serviceType: String
    public var characteristicType: String
    public var name: String
    public var value: ReadingValue
    public var format: String
    public var unit: String?
    public var observedAt: Date

    public init(service: String, serviceType: String, characteristicType: String, name: String,
                value: ReadingValue, format: String, unit: String?, observedAt: Date) {
        self.service = service
        self.serviceType = serviceType
        self.characteristicType = characteristicType
        self.name = name
        self.value = value
        self.format = format
        self.unit = unit
        self.observedAt = observedAt
    }

    enum CodingKeys: String, CodingKey {
        case service, name, value, format, unit
        case serviceType = "service_type"
        case characteristicType = "characteristic_type"
        case observedAt = "observed_at"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(service, forKey: .service)
        try c.encode(serviceType, forKey: .serviceType)
        try c.encode(characteristicType, forKey: .characteristicType)
        try c.encode(name, forKey: .name)
        try c.encode(value, forKey: .value)
        try c.encode(format, forKey: .format)
        try c.encode(unit, forKey: .unit)
        try c.encode(observedAt, forKey: .observedAt)
    }
}

/// `number | bool | string | null`.
public enum ReadingValue: Codable, Equatable, Sendable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case null

    /// A HomeKit characteristic value. HomeKit hands numbers and bools alike as
    /// `NSNumber`, so the metadata format decides which one it is. Anything that
    /// is not a number or a string (TLV8 data, for one) is `null`.
    public init(homeKitValue value: Any?, format: String) {
        switch value {
        case let number as NSNumber:
            self = format == "bool" ? .bool(number.boolValue) : .number(number.doubleValue)
        case let string as String:
            self = .string(string)
        default:
            self = .null
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let bool = try? c.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? c.decode(Double.self) {
            self = .number(number)
        } else {
            self = .string(try c.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let number): try c.encode(number)
        case .bool(let bool): try c.encode(bool)
        case .string(let string): try c.encode(string)
        case .null: try c.encodeNil()
        }
    }
}

/// The one JSON form of a snapshot: ISO-8601 UTC times with a `Z`.
public enum SnapshotJSON {
    public static func encode(_ snapshot: Snapshot) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    }

    public static func decode(_ json: String) throws -> Snapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Snapshot.self, from: Data(json.utf8))
    }
}
