import Foundation
import HomeDataCore
import HomeKit

/// The app's HomeKit reads. It reads the home and turns it into SPEC.md
/// devices; snapshots never write a characteristic. The homeowner's local
/// controls live in HomeControl.swift.
@MainActor
final class HomeReader: NSObject, HMHomeManagerDelegate, HMAccessoryDelegate {
    var onHomesChange: () -> Void = {}
    /// A value arrived after the last snapshot was assembled: a read that
    /// answered late, or a change HomeKit notified. The dashboard shows it now
    /// rather than at the next publish.
    var onValuesArrived: () -> Void = {}
    private var dashboardRefreshScheduled = false
    /// How the last snapshot's reads went, for the dashboard.
    private(set) var lastReads: ReadTally?

    private let manager = HMHomeManager()
    /// When each characteristic's value last arrived, from reads and notifications.
    private var observations = Observations<UUID>()

    override init() {
        super.init()
        manager.delegate = self
    }

    /// One install publishes one home: the first one HomeKit lists.
    var home: HMHome? { manager.homes.first }

    var hasHome: Bool { home != nil }

    /// The published Home's name and `HMHome.uniqueIdentifier`, which differs
    /// on each device (SPEC.md, "Home id").
    var homeIdentity: (name: String, homeKitID: String)? {
        home.map { ($0.name, $0.uniqueIdentifier.uuidString.lowercased()) }
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        MainActor.assumeIsolated { onHomesChange() }
    }

    /// HomeKit pushed a new value: it counts as observed now, in the
    /// background too (SPEC.md, "Reads").
    nonisolated func accessory(_ accessory: HMAccessory, service: HMService,
                               didUpdateValueFor characteristic: HMCharacteristic) {
        let id = characteristic.uniqueIdentifier
        let arrived = Date()
        Task { @MainActor in self.record(id, at: arrived) }
    }

    /// Reads every readable characteristic now and assembles the snapshot from
    /// the values that are current: those that answered within the read
    /// deadline, late answers and HomeKit's notified changes (SPEC.md, "Reads").
    /// A flaky accessory never holds up the snapshot, the publish timer or a wake.
    /// The snapshot with every device, and each device with its room's id, so
    /// the caller can leave out the devices the homeowner excluded.
    func snapshot(of ref: HomeRef, owners: [String], readers: [String]) async -> (snapshot: Snapshot, devices: [PlacedDevice])? {
        guard let home else { return nil }
        listen(to: home)
        let tally = await read(home)
        let now = Date()
        let info = Bundle.main.infoDictionary
        let agent = AgentInfo(version: info?["CFBundleShortVersionString"] as? String ?? "",
                              platform: ProcessInfo.processInfo.isMacCatalystApp ? "macCatalyst" : "iPadOS")
        let placed = placedDevices(of: home, at: now)
        let snapshot = Snapshot(takenAt: now, home: ref, owners: owners, readers: readers, agent: agent,
                                devices: placed.map(\.device))
        lastReads = ReadTally(asked: tally.asked, answered: tally.answered, refused: tally.refused,
                              published: placed.reduce(0) { $0 + $1.device.readings.count })
        return (snapshot, placed)
    }

    /// Every device as the values current at `now` describe it, read from what
    /// HomeKit has already delivered. Reads nothing.
    private func placedDevices(of home: HMHome, at now: Date) -> [PlacedDevice] {
        home.accessories.map { accessory in
            let primary = accessory.services.first(where: \.isPrimaryService)
            let power = powerState(accessory, now)
            return PlacedDevice(device: device(accessory, now),
                                roomID: accessory.room?.uniqueIdentifier.uuidString.lowercased(),
                                primaryService: primary?.name, primaryServiceType: primary?.serviceType,
                                hasPowerToggle: power.hasToggle, powerOn: power.isOn)
        }
    }

    /// The dashboard's devices from the values current now, without reading
    /// HomeKit again.
    func currentDevices() -> [PlacedDevice]? {
        home.map { placedDevices(of: $0, at: Date()) }
    }

    /// Keeps a value HomeKit delivered and lets the dashboard show it.
    private func record(_ id: UUID, at time: Date) {
        observations.record(id, at: time)
        guard !dashboardRefreshScheduled else { return }
        dashboardRefreshScheduled = true
        Task { @MainActor in
            self.dashboardRefreshScheduled = false
            self.onValuesArrived()
        }
    }

    /// Becomes each accessory's delegate and asks HomeKit to notify every
    /// characteristic that can notify, once each. Turning one on is refused in
    /// the background too, so this retries each snapshot until it has taken.
    private func listen(to home: HMHome) {
        for accessory in home.accessories {
            accessory.delegate = self
            for characteristic in accessory.services.flatMap(\.characteristics)
            where characteristic.properties.contains(HMCharacteristicPropertySupportsEventNotification)
                && !characteristic.isNotificationEnabled {
                Task { try? await characteristic.enableNotification(true) }
            }
        }
    }

    /// Asks every readable characteristic for its value at once and waits at
    /// most the read deadline. Every answer is recorded when it arrives, a late
    /// one too, so the next snapshot has it; refusals are counted by HomeKit
    /// error code.
    private func read(_ home: HMHome) async -> (asked: Int, answered: Int, refused: [Int: Int]) {
        let readable = home.accessories.flatMap(\.services).flatMap(\.characteristics).filter(\.isReadable)
        let byID = Dictionary(readable.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let refused = Refusals()
        let answered = await BoundedReads.run(Set(byID.keys), deadline: HomeDataSpec.readDeadline) { @MainActor id in
            guard let characteristic = byID[id] else { return nil }
            // In its own task, so the deadline cancelling this one does not
            // cancel the read: a late answer is still recorded when it arrives.
            let outcome = await Task { @MainActor () -> Result<Date, any Error> in
                do {
                    try await characteristic.readValue()
                } catch {
                    return .failure(error)
                }
                let arrived = Date()
                self.record(id, at: arrived)
                return .success(arrived)
            }.value
            switch outcome {
            case .success(let arrived): return arrived
            case .failure(let error):
                refused.counts[(error as NSError).code, default: 0] += 1
                return nil
            }
        }
        return (byID.count, answered.count, refused.counts)
    }

    /// When a characteristic's value arrived, if the snapshot taken at `now` publishes it.
    private func observed(_ characteristic: HMCharacteristic, _ now: Date) -> Date? {
        observations.observedAt(characteristic.uniqueIdentifier, now: now,
                                notifying: characteristic.isNotificationEnabled)
    }

    /// An accessory none of whose values is current goes out unreachable,
    /// with nothing read; otherwise it carries the current values.
    private func device(_ accessory: HMAccessory, _ now: Date) -> Device {
        let services = accessory.services
        let measured = services.filter { ![HMServiceTypeAccessoryInformation, HMServiceTypeBattery].contains($0.serviceType) }
        let heard = services.flatMap(\.characteristics).contains { observed($0, now) != nil }
        let device = Device(
            deviceID: DeviceID.forAccessory(accessory.uniqueIdentifier),
            accessory: accessory.name,
            room: accessory.room?.name ?? "",
            manufacturer: accessory.manufacturer,
            model: accessory.model,
            category: accessory.category.categoryType,
            reachable: accessory.isReachable,
            battery: services.first { $0.serviceType == HMServiceTypeBattery }.flatMap { battery($0, now) },
            readings: measured.flatMap { readings($0, now) }
        )
        return heard ? device : device.unanswered
    }

    /// Whether the accessory has the writable power characteristic the On/Off
    /// toggle writes, and that characteristic's state when its value is current.
    /// Reads nothing: it uses the values the snapshot's reads and HomeKit's
    /// notifications already delivered.
    private func powerState(_ accessory: HMAccessory, _ now: Date) -> (hasToggle: Bool, isOn: Bool?) {
        guard let power = powerCharacteristic(accessory) else { return (false, nil) }
        guard power.isReadable, observed(power, now) != nil, let value = power.value as? NSNumber else {
            return (true, nil)
        }
        return (true, value.boolValue)
    }

    /// The Battery service's current values; `nil` when none of them is
    /// current, rather than a battery with no level.
    private func battery(_ service: HMService, _ now: Date) -> Battery? {
        func value(_ type: String) -> Int? {
            guard let characteristic = service.characteristics.first(where: { $0.characteristicType == type }),
                  observed(characteristic, now) != nil else { return nil }
            return (characteristic.value as? NSNumber)?.intValue
        }
        let level = value(HMCharacteristicTypeBatteryLevel)
        let low = value(HMCharacteristicTypeStatusLowBattery)
        let charging = value(HMCharacteristicTypeChargingState)
        guard level != nil || low != nil || charging != nil else { return nil }
        return Battery(level: level, statusLowBattery: low, chargingState: charging)
    }

    /// Every characteristic whose value is current, stamped with when it
    /// arrived. One HomeKit has not delivered, or delivered too long ago with
    /// nothing keeping it current, is left out rather than sent stale.
    private func readings(_ service: HMService, _ now: Date) -> [Reading] {
        service.characteristics.compactMap { characteristic in
            guard let observed = observed(characteristic, now) else { return nil }
            let format = characteristic.metadata?.format ?? ""
            return Reading(
                service: service.name,
                serviceType: service.serviceType,
                characteristicType: characteristic.characteristicType,
                name: characteristic.localizedDescription,
                value: ReadingValue(homeKitValue: characteristic.value, format: format),
                format: format,
                unit: characteristic.metadata?.units.map { Self.units[$0] ?? $0 },
                observedAt: observed
            )
        }
    }

    /// SPEC.md's unit symbols. A unit not listed passes through as HomeKit names it.
    private static let units = [
        HMCharacteristicMetadataUnitsCelsius: "°C",
        HMCharacteristicMetadataUnitsFahrenheit: "°F",
        HMCharacteristicMetadataUnitsPercentage: "%",
        HMCharacteristicMetadataUnitsArcDegree: "deg",
        HMCharacteristicMetadataUnitsLux: "lx",
        HMCharacteristicMetadataUnitsSeconds: "s",
        HMCharacteristicMetadataUnitsMicrogramsPerCubicMeter: "µg/m³",
        HMCharacteristicMetadataUnitsPartsPerMillion: "ppm",
    ]
}

/// One snapshot's read refusals by HomeKit error code, counted on the main actor.
@MainActor
private final class Refusals {
    var counts: [Int: Int] = [:]
}
