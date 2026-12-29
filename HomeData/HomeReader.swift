import Foundation
import HomeDataCore
import HomeKit

/// The app's HomeKit reads. It reads the home and turns it into SPEC.md
/// devices; snapshots never write a characteristic. The homeowner's local
/// controls live in HomeControl.swift.
@MainActor
final class HomeReader: NSObject, HMHomeManagerDelegate {
    var onHomesChange: () -> Void = {}

    private let manager = HMHomeManager()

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

    /// Reads every readable characteristic now and assembles the snapshot from
    /// whatever answered within the read deadline, so a flaky accessory never
    /// holds up the snapshot, the publish timer or a wake.
    /// The snapshot with every device, and each device with its room's id, so
    /// the caller can leave out the devices the homeowner excluded.
    func snapshot(of ref: HomeRef, owners: [String], readers: [String]) async -> (snapshot: Snapshot, devices: [PlacedDevice])? {
        guard let home else { return nil }
        let answered = await read(home)
        let info = Bundle.main.infoDictionary
        let agent = AgentInfo(version: info?["CFBundleShortVersionString"] as? String ?? "",
                              platform: ProcessInfo.processInfo.isMacCatalystApp ? "macCatalyst" : "iPadOS")
        let placed = home.accessories.map {
            PlacedDevice(device: device($0, answered), roomID: $0.room?.uniqueIdentifier.uuidString.lowercased())
        }
        let snapshot = Snapshot(takenAt: Date(), home: ref, owners: owners, readers: readers, agent: agent,
                                devices: placed.map(\.device))
        return (snapshot, placed)
    }

    /// Asks every readable characteristic for its value at once and returns when
    /// each one that answered within the deadline did, keyed by characteristic.
    private func read(_ home: HMHome) async -> [UUID: Date] {
        let readable = home.accessories.flatMap(\.services).flatMap(\.characteristics).filter(\.isReadable)
        let byID = Dictionary(readable.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        return await BoundedReads.run(Set(byID.keys), deadline: HomeDataSpec.readDeadline) { @MainActor id in
            guard let characteristic = byID[id], (try? await characteristic.readValue()) != nil else { return nil }
            return Date()
        }
    }

    /// An accessory none of whose reads answered goes out unreachable, with
    /// nothing read; otherwise it carries what answered.
    private func device(_ accessory: HMAccessory, _ answered: [UUID: Date]) -> Device {
        let services = accessory.services
        let measured = services.filter { ![HMServiceTypeAccessoryInformation, HMServiceTypeBattery].contains($0.serviceType) }
        let heard = services.flatMap(\.characteristics).contains { answered[$0.uniqueIdentifier] != nil }
        let device = Device(
            deviceID: DeviceID.forAccessory(accessory.uniqueIdentifier),
            accessory: accessory.name,
            room: accessory.room?.name ?? "",
            manufacturer: accessory.manufacturer,
            model: accessory.model,
            category: accessory.category.categoryType,
            reachable: accessory.isReachable,
            battery: services.first { $0.serviceType == HMServiceTypeBattery }.map { battery($0, answered) },
            readings: measured.flatMap { readings($0, answered) }
        )
        return heard ? device : device.unanswered
    }

    /// The Battery service's values that answered this time.
    private func battery(_ service: HMService, _ answered: [UUID: Date]) -> Battery {
        func value(_ type: String) -> Int? {
            guard let characteristic = service.characteristics.first(where: { $0.characteristicType == type }),
                  answered[characteristic.uniqueIdentifier] != nil else { return nil }
            return (characteristic.value as? NSNumber)?.intValue
        }
        return Battery(level: value(HMCharacteristicTypeBatteryLevel),
                       statusLowBattery: value(HMCharacteristicTypeStatusLowBattery),
                       chargingState: value(HMCharacteristicTypeChargingState))
    }

    /// Every characteristic that answered this time, stamped with when it did.
    /// One that failed or missed the deadline is left out rather than sent with
    /// an old value.
    private func readings(_ service: HMService, _ answered: [UUID: Date]) -> [Reading] {
        service.characteristics.compactMap { characteristic in
            guard let observed = answered[characteristic.uniqueIdentifier] else { return nil }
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
