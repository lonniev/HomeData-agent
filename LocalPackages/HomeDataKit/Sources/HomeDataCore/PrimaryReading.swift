import Foundation

/// HAP ids, as `HMService.serviceType` and `HMCharacteristic.characteristicType`
/// report them: `0000XXXX-0000-1000-8000-0026BB765291`.
enum HAP {
    static func id(_ short: String) -> String { "0000\(short)-0000-1000-8000-0026BB765291" }

    static func same(_ lhs: String, _ rhs: String) -> Bool { lhs.caseInsensitiveCompare(rhs) == .orderedSame }

    // Services
    static let fan = id("0040")
    static let garageDoorOpener = id("0041")
    static let lightbulb = id("0043")
    static let lockMechanism = id("0045")
    static let outlet = id("0047")
    static let `switch` = id("0049")
    static let thermostat = id("004A")
    static let securitySystem = id("007E")
    static let carbonMonoxideSensor = id("007F")
    static let contactSensor = id("0080")
    static let door = id("0081")
    static let humiditySensor = id("0082")
    static let leakSensor = id("0083")
    static let lightSensor = id("0084")
    static let motionSensor = id("0085")
    static let occupancySensor = id("0086")
    static let smokeSensor = id("0087")
    static let temperatureSensor = id("008A")
    static let window = id("008B")
    static let windowCovering = id("008C")
    static let airQualitySensor = id("008D")
    static let batteryService = id("0096")
    static let carbonDioxideSensor = id("0097")
    static let fanV2 = id("00B7")
    static let slats = id("00B9")
    static let airPurifier = id("00BB")
    static let heaterCooler = id("00BC")
    static let humidifierDehumidifier = id("00BD")
    static let irrigationSystem = id("00CF")
    static let valve = id("00D0")
    static let faucet = id("00D7")

    // Characteristics
    static let brightness = id("0008")
    static let currentDoorState = id("000E")
    static let currentHeatingCoolingState = id("000F")
    static let currentRelativeHumidity = id("0010")
    static let currentTemperature = id("0011")
    static let lockCurrentState = id("001D")
    static let motionDetected = id("0022")
    static let on = DeviceControls.powerState
    static let outletInUse = id("0026")
    static let rotationSpeed = id("0029")
    static let targetTemperature = id("0035")
    static let securitySystemCurrentState = id("0066")
    static let batteryLevel = id("0068")
    static let pm25 = id("00C6")
    static let carbonMonoxideDetected = id("0069")
    static let contactSensorState = id("006A")
    static let currentAmbientLightLevel = id("006B")
    static let currentPosition = id("006D")
    static let leakDetected = id("0070")
    static let occupancyDetected = id("0071")
    static let smokeDetected = id("0076")
    static let carbonMonoxideLevel = id("0090")
    static let carbonDioxideDetected = id("0092")
    static let carbonDioxideLevel = id("0093")
    static let airQuality = id("0095")
    static let currentAirPurifierState = id("00A9")
    static let currentSlatState = id("00AA")
    static let currentFanState = id("00AF")
    static let active = DeviceControls.active
    static let currentHeaterCoolerState = id("00B1")
    static let currentHumidifierDehumidifierState = id("00B3")
    static let inUse = id("00D2")
}

/// What a device card shows as the device's main reading, chosen from the
/// readings the last snapshot already carries, so the card adds no HomeKit read.
public enum PrimaryReading {
    /// The chosen reading: one of the snapshot's readings, or the battery level.
    public enum Choice: Equatable, Sendable {
        case reading(Reading)
        case battery(level: Int)
    }

    /// Why a card has no reading to show.
    public enum Missing: Equatable, Sendable {
        /// The accessory is unreachable, or nothing was heard from it.
        case unreachable
        /// The accessory is reachable, but none of its values is current.
        case stale
    }

    /// The reading a card shows, or why it shows none.
    public enum Selection: Equatable, Sendable {
        case reading(Choice)
        case missing(Missing)
    }

    /// The readings that best describe each kind of service, best first.
    static let preferred: [String: [String]] = [
        HAP.thermostat: [HAP.currentTemperature, HAP.currentRelativeHumidity, HAP.currentHeatingCoolingState],
        HAP.temperatureSensor: [HAP.currentTemperature],
        HAP.humiditySensor: [HAP.currentRelativeHumidity],
        HAP.lightbulb: [HAP.on, HAP.brightness],
        HAP.switch: [HAP.on],
        HAP.outlet: [HAP.on, HAP.outletInUse],
        HAP.fan: [HAP.on, HAP.rotationSpeed],
        HAP.fanV2: [HAP.active, HAP.currentFanState, HAP.rotationSpeed],
        HAP.airPurifier: [HAP.active, HAP.currentAirPurifierState],
        HAP.heaterCooler: [HAP.currentTemperature, HAP.active, HAP.currentHeaterCoolerState],
        HAP.humidifierDehumidifier: [HAP.currentRelativeHumidity, HAP.active, HAP.currentHumidifierDehumidifierState],
        HAP.lockMechanism: [HAP.lockCurrentState],
        HAP.contactSensor: [HAP.contactSensorState],
        HAP.motionSensor: [HAP.motionDetected],
        HAP.occupancySensor: [HAP.occupancyDetected],
        HAP.leakSensor: [HAP.leakDetected],
        HAP.smokeSensor: [HAP.smokeDetected],
        HAP.carbonMonoxideSensor: [HAP.carbonMonoxideDetected, HAP.carbonMonoxideLevel],
        HAP.carbonDioxideSensor: [HAP.carbonDioxideLevel, HAP.carbonDioxideDetected],
        HAP.lightSensor: [HAP.currentAmbientLightLevel],
        HAP.airQualitySensor: [HAP.airQuality, HAP.currentTemperature, HAP.currentRelativeHumidity],
        HAP.garageDoorOpener: [HAP.currentDoorState],
        HAP.door: [HAP.currentPosition, HAP.currentDoorState],
        HAP.window: [HAP.currentPosition, HAP.currentDoorState],
        HAP.windowCovering: [HAP.currentPosition],
        HAP.securitySystem: [HAP.securitySystemCurrentState],
        HAP.valve: [HAP.active, HAP.inUse],
        HAP.faucet: [HAP.active],
        HAP.irrigationSystem: [HAP.active, HAP.inUse],
        HAP.slats: [HAP.currentSlatState],
        HAP.batteryService: [HAP.batteryLevel],
    ]

    /// For a service of no known kind, and for readings outside the primary
    /// service: measured values first, then states, then settings such as
    /// targets and brightness. Battery level comes last of all.
    static let general = [
        HAP.currentTemperature, HAP.currentRelativeHumidity, HAP.airQuality, HAP.carbonDioxideLevel,
        HAP.pm25, HAP.currentAmbientLightLevel, HAP.contactSensorState, HAP.motionDetected,
        HAP.occupancyDetected, HAP.leakDetected, HAP.smokeDetected, HAP.carbonMonoxideDetected,
        HAP.carbonDioxideDetected, HAP.lockCurrentState, HAP.currentDoorState, HAP.securitySystemCurrentState,
        HAP.on, HAP.active, HAP.currentPosition, HAP.outletInUse, HAP.inUse, HAP.currentHeatingCoolingState,
        HAP.currentFanState, HAP.currentAirPurifierState, HAP.currentHeaterCoolerState,
        HAP.currentHumidifierDehumidifierState, HAP.rotationSpeed, HAP.brightness, HAP.targetTemperature,
    ]

    /// The card's reading for a device.
    ///
    /// 1. In the primary service, the first of that service kind's preferred readings that is current.
    /// 2. Otherwise, in the primary service, the best current reading by the general order,
    ///    or else its first current reading.
    /// 3. Otherwise, the best current reading of any other service by the general order,
    ///    or else the first current reading.
    /// 4. Otherwise, the battery level, when it is current.
    /// 5. Otherwise, none: unreachable when the device is, stale when it is reachable.
    ///
    /// `primaryService` is the primary service's `service` name as the snapshot
    /// records it, and `primaryServiceType` its type, so a second service with
    /// the same name is not mistaken for it. Ties keep the snapshot's order.
    public static func select(for device: Device, primaryService: String?,
                              primaryServiceType: String?) -> Selection {
        let readings = device.readings.filter { $0.value != .null }
        let primary = readings.filter { reading in
            guard let primaryService, let primaryServiceType else { return false }
            return reading.service == primaryService && HAP.same(reading.serviceType, primaryServiceType)
        }

        if let type = primaryServiceType,
           let list = preferred.first(where: { HAP.same($0.key, type) })?.value,
           let best = best(primary, by: list) {
            return .reading(.reading(best))
        }
        if let reading = best(primary, by: general) ?? primary.first { return .reading(.reading(reading)) }
        let others = readings.filter { reading in !primary.contains(reading) }
        if let reading = best(others, by: general) ?? others.first { return .reading(.reading(reading)) }
        if let level = device.battery?.level { return .reading(.battery(level: level)) }
        return .missing(device.reachable ? .stale : .unreachable)
    }

    /// The reading whose characteristic comes first in `order`; `nil` when none is listed.
    private static func best(_ readings: [Reading], by order: [String]) -> Reading? {
        readings.enumerated()
            .compactMap { index, reading -> (rank: Int, index: Int, reading: Reading)? in
                guard let rank = order.firstIndex(where: { HAP.same($0, reading.characteristicType) }) else { return nil }
                return (rank, index, reading)
            }
            .min { ($0.rank, $0.index) < ($1.rank, $1.index) }?
            .reading
    }
}
