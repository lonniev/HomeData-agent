import Foundation
import HomeDataCore
import HomeKit

/// The app's only HomeKit code. It reads the home and turns it into SPEC.md
/// devices; it never writes a characteristic.
@MainActor
final class HomeReader: NSObject, HMHomeManagerDelegate {
    var onHomesChange: () -> Void = {}

    private let manager = HMHomeManager()
    /// When each characteristic's current value last arrived from HomeKit.
    private var observedAt: [UUID: Date] = [:]

    override init() {
        super.init()
        manager.delegate = self
    }

    /// One install publishes one home: the first one HomeKit lists.
    private var home: HMHome? { manager.homes.first }

    var hasHome: Bool { home != nil }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        MainActor.assumeIsolated { onHomesChange() }
    }

    /// Reads every readable characteristic now, then assembles the snapshot.
    func snapshot(owners: [String]) async -> Snapshot? {
        guard let home else { return nil }
        await refresh(home)
        let info = Bundle.main.infoDictionary
        let agent = AgentInfo(version: info?["CFBundleShortVersionString"] as? String ?? "",
                              platform: ProcessInfo.processInfo.isMacCatalystApp ? "macCatalyst" : "iPadOS")
        return Snapshot(takenAt: Date(), home: home.name, owners: owners, agent: agent,
                        devices: home.accessories.map(device))
    }

    /// Asks every accessory for its readable values at once and notes when each
    /// one answers. An unreachable accessory's values keep their last time.
    private func refresh(_ home: HMHome) async {
        let readable = home.accessories.flatMap(\.services).flatMap(\.characteristics).filter(\.isReadable)
        await withTaskGroup(of: Void.self) { group in
            for characteristic in readable {
                group.addTask { @MainActor in
                    if (try? await characteristic.readValue()) != nil {
                        self.observedAt[characteristic.uniqueIdentifier] = Date()
                    }
                }
            }
        }
    }

    private func device(_ accessory: HMAccessory) -> Device {
        let services = accessory.services
        let measured = services.filter { ![HMServiceTypeAccessoryInformation, HMServiceTypeBattery].contains($0.serviceType) }
        return Device(
            deviceID: DeviceID.forAccessory(accessory.uniqueIdentifier),
            accessory: accessory.name,
            room: accessory.room?.name ?? "",
            manufacturer: accessory.manufacturer,
            model: accessory.model,
            category: accessory.category.categoryType,
            reachable: accessory.isReachable,
            battery: services.first { $0.serviceType == HMServiceTypeBattery }.map(battery),
            readings: measured.flatMap(readings)
        )
    }

    private func battery(_ service: HMService) -> Battery {
        func value(_ type: String) -> Int? {
            (service.characteristics.first { $0.characteristicType == type }?.value as? NSNumber)?.intValue
        }
        return Battery(level: value(HMCharacteristicTypeBatteryLevel),
                       statusLowBattery: value(HMCharacteristicTypeStatusLowBattery),
                       chargingState: value(HMCharacteristicTypeChargingState))
    }

    /// Every readable characteristic HomeKit has given a value. One that has
    /// never answered has no value and no time to report, so it waits until it does.
    private func readings(_ service: HMService) -> [Reading] {
        service.characteristics.filter(\.isReadable).compactMap { characteristic in
            guard let observed = observedAt[characteristic.uniqueIdentifier] else { return nil }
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

private extension HMCharacteristic {
    var isReadable: Bool { properties.contains(HMCharacteristicPropertyReadable) }
}
