import Foundation

/// Which sensors the homeowner leaves out of published snapshots, keyed by
/// the stable ids: a device's uuid5 `device_id` and `HMRoom.uniqueIdentifier`.
/// Anything not listed is included, so new devices start included.
public struct DeviceSelection: Codable, Equatable, Sendable {
    public var excludedDevices: Set<String> = []
    public var excludedRooms: Set<String> = []

    public init(excludedDevices: Set<String> = [], excludedRooms: Set<String> = []) {
        self.excludedDevices = excludedDevices
        self.excludedRooms = excludedRooms
    }

    /// A device is included unless it, or the room it is in, is excluded.
    public func includes(deviceID: String, roomID: String?) -> Bool {
        if excludedDevices.contains(deviceID) { return false }
        if let roomID, excludedRooms.contains(roomID) { return false }
        return true
    }

    public func isRoomExcluded(_ roomID: String?) -> Bool {
        roomID.map { excludedRooms.contains($0) } ?? false
    }

    /// The devices a snapshot carries: only those included.
    public func included(_ devices: [PlacedDevice]) -> [Device] {
        devices.filter { includes(deviceID: $0.device.deviceID, roomID: $0.roomID) }.map(\.device)
    }

    public mutating func setDevice(_ deviceID: String, included: Bool) {
        if included { excludedDevices.remove(deviceID) } else { excludedDevices.insert(deviceID) }
    }

    public mutating func setRoom(_ roomID: String, included: Bool) {
        if included { excludedRooms.remove(roomID) } else { excludedRooms.insert(roomID) }
    }
}

/// A device and the id of the room it is in, which the snapshot itself does
/// not carry (it carries the room's name).
public struct PlacedDevice: Equatable, Sendable, Identifiable {
    public var device: Device
    public var roomID: String?
    /// The accessory's primary service, by the name and type the snapshot's
    /// readings record, for the card's primary reading. Not published.
    public var primaryService: String?
    public var primaryServiceType: String?
    /// Whether the accessory has a writable Power State or Active characteristic,
    /// so its card shows the On/Off toggle. Not published.
    public var hasPowerToggle: Bool
    /// The toggle's state when its characteristic's value is current; `nil` when
    /// it is not, or when there is no toggle. Not published.
    public var powerOn: Bool?
    public var id: String { device.deviceID }

    public init(device: Device, roomID: String?, primaryService: String? = nil, primaryServiceType: String? = nil,
                hasPowerToggle: Bool = false, powerOn: Bool? = nil) {
        self.device = device
        self.roomID = roomID
        self.primaryService = primaryService
        self.primaryServiceType = primaryServiceType
        self.hasPowerToggle = hasPowerToggle
        self.powerOn = powerOn
    }
}
