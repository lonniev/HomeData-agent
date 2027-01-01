import Foundation
import HomeDataCore
import HomeKit

/// What HomeKit exposes about one accessory, for the device detail sheet.
/// HomeKit has no IP or MAC address, so the sheet says so rather than guess.
struct DeviceIdentity {
    var name: String
    var room: String
    var manufacturer: String?
    var model: String?
    var serialNumber: String?
    var firmware: String?
    var hardware: String?
    /// The category's name for people, such as "Lightbulb".
    var category: String
    /// `HMAccessory.uniqueIdentifier`, lowercase.
    var uniqueIdentifier: String
    /// SPEC.md's `device_id`, the uuid5 derived from the unique identifier.
    var deviceID: String
    var bridged: Bool
    /// The bridge that vends this accessory, when HomeKit lists one.
    var bridge: String?
    var reachable: Bool
    /// Set only for Matter accessories.
    var matterNodeID: UInt64?
    /// Whether the accessory has a writable power characteristic for the toggle.
    var hasPowerToggle: Bool
    /// The toggle's current state, if it could be read.
    var isOn: Bool?
    /// Whether the accessory can be asked to identify itself.
    var canIdentify: Bool
}

/// Why a local control did not work, as a short message for the sheet.
enum ControlFailure: Error {
    case gone
    case unreachable
    case unsupported
    case timedOut
    case failed

    var message: String {
        switch self {
        case .gone: "This device is no longer in the home."
        case .unreachable: "Device is unreachable."
        case .unsupported: "This device doesn't support that control."
        case .timedOut: "The device didn't answer in time."
        case .failed: "The device refused the change."
        }
    }
}

/// The app's local device controls: reading a device's identity, and the
/// On/Off toggle and Identify button the homeowner uses to confirm which
/// physical device is which. Nothing here publishes or touches the snapshot.
extension HomeReader {
    /// The accessory's identity. Its Accessory Information values (serial,
    /// firmware, hardware) are read fresh, within the read deadline.
    func identity(of deviceID: String) async -> DeviceIdentity? {
        guard let home, let accessory = accessory(deviceID) else { return nil }
        let info = accessory.services.first { $0.serviceType == HMServiceTypeAccessoryInformation }
        let readable = ((info?.characteristics ?? nil) ?? []).filter { $0.isReadable }
        let byID = Dictionary(readable.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let answered = await BoundedReads.run(Set(byID.keys), deadline: HomeDataSpec.readDeadline) { @MainActor id in
            guard let characteristic = byID[id], (try? await characteristic.readValue()) != nil else { return nil }
            return Date()
        }
        func infoValue(_ type: String) -> String? {
            guard let c = readable.first(where: { $0.characteristicType == type }),
                  answered[c.uniqueIdentifier] != nil else { return nil }
            return (c.value as? String).flatMap { $0.isEmpty ? nil : $0 }
        }

        let power = powerCharacteristic(accessory)
        var isOn: Bool?
        if let power, accessory.isReachable {
            let read = await BoundedReads.run([power.uniqueIdentifier], deadline: HomeDataSpec.readDeadline) { @MainActor _ in
                (try? await power.readValue()) != nil ? Date() : nil
            }
            if read[power.uniqueIdentifier] != nil { isOn = (power.value as? NSNumber)?.boolValue }
        }

        let bridge = accessory.isBridged ? home.accessories.first {
            $0.uniqueIdentifier != accessory.uniqueIdentifier
                && ($0.uniqueIdentifiersForBridgedAccessories ?? []).contains(accessory.uniqueIdentifier)
        } : nil

        return DeviceIdentity(
            name: accessory.name,
            room: accessory.room?.name ?? "",
            manufacturer: accessory.manufacturer ?? infoValue(HMCharacteristicTypeManufacturer),
            model: accessory.model ?? infoValue(HMCharacteristicTypeModel),
            serialNumber: infoValue(HMCharacteristicTypeSerialNumber),
            firmware: accessory.firmwareVersion ?? infoValue(HMCharacteristicTypeFirmwareVersion),
            hardware: infoValue(HMCharacteristicTypeHardwareVersion),
            category: accessory.category.localizedDescription,
            uniqueIdentifier: accessory.uniqueIdentifier.uuidString.lowercased(),
            deviceID: DeviceID.forAccessory(accessory.uniqueIdentifier),
            bridged: accessory.isBridged,
            bridge: bridge?.name,
            reachable: accessory.isReachable,
            matterNodeID: accessory.matterNodeID,
            hasPowerToggle: power != nil,
            isOn: isOn,
            canIdentify: accessory.supportsIdentify
                || DeviceControls.identifyCharacteristic(among: candidates(accessory)) != nil
        )
    }

    /// Switches the accessory's power characteristic and returns how long the
    /// accessory took to accept that, and the state read back afterwards, or
    /// `nil` if it could not be read back.
    func setPower(_ on: Bool, of deviceID: String) async throws(ControlFailure) -> (state: Bool?, accepted: Duration) {
        let accessory = try reachableAccessory(deviceID)
        guard let power = powerCharacteristic(accessory) else { throw .unsupported }
        let start = ContinuousClock.now
        try await attempt { try await power.writeValue(on) }
        let accepted = ContinuousClock.now - start
        let read = await BoundedReads.run([power.uniqueIdentifier], deadline: HomeDataSpec.readDeadline) { @MainActor _ in
            (try? await power.readValue()) != nil ? Date() : nil
        }
        return (read[power.uniqueIdentifier] != nil ? (power.value as? NSNumber)?.boolValue : nil, accepted)
    }

    /// Asks the accessory to identify itself, usually by blinking or beeping.
    func identify(_ deviceID: String) async throws(ControlFailure) {
        let accessory = try reachableAccessory(deviceID)
        if accessory.supportsIdentify {
            try await attempt { try await accessory.identify() }
        } else if let index = DeviceControls.identifyCharacteristic(among: candidates(accessory)) {
            let identify = characteristics(accessory)[index]
            try await attempt { try await identify.writeValue(true) }
        } else {
            throw .unsupported
        }
    }

    private func accessory(_ deviceID: String) -> HMAccessory? {
        home?.accessories.first { DeviceID.forAccessory($0.uniqueIdentifier) == deviceID }
    }

    private func reachableAccessory(_ deviceID: String) throws(ControlFailure) -> HMAccessory {
        guard let accessory = accessory(deviceID) else { throw .gone }
        guard accessory.isReachable else { throw .unreachable }
        return accessory
    }

    /// Runs a HomeKit write under the read deadline and maps failures to plain outcomes.
    private func attempt(_ work: @escaping @MainActor () async throws -> Void) async throws(ControlFailure) {
        do {
            try await Deadline.run(HomeDataSpec.readDeadline, work)
        } catch is Deadline.TimedOut {
            throw .timedOut
        } catch {
            throw .failed
        }
    }

    func characteristics(_ accessory: HMAccessory) -> [HMCharacteristic] {
        accessory.services.flatMap { $0.characteristics ?? [] }
    }

    func candidates(_ accessory: HMAccessory) -> [DeviceControls.Candidate] {
        characteristics(accessory).map {
            DeviceControls.Candidate(type: $0.characteristicType,
                                     writable: $0.properties.contains(HMCharacteristicPropertyWritable))
        }
    }

    func powerCharacteristic(_ accessory: HMAccessory) -> HMCharacteristic? {
        DeviceControls.powerToggle(among: candidates(accessory)).map { characteristics(accessory)[$0] }
    }
}

extension HMCharacteristic {
    var isReadable: Bool { properties.contains(HMCharacteristicPropertyReadable) }
}
