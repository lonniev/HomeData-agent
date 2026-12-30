import Foundation

/// The SF Symbol a device card shows for its device, chosen the same way as
/// the card's primary reading, so the icon matches the value beside it.
public enum DeviceIcon {
    /// A card's icon: an SF Symbol name, and whether the device is in a state
    /// worth noticing (open, unlocked, motion, a leak, smoke, an alarm), which
    /// the card draws in its alert color instead of gold.
    public struct Icon: Equatable, Sendable {
        public var symbol: String
        public var alert: Bool

        public init(symbol: String, alert: Bool) {
            self.symbol = symbol
            self.alert = alert
        }
    }

    /// The kind of device or sensor an icon stands for.
    enum Kind: Equatable {
        case temperature, humidity, contact, motion, ambientLight, air, leak, smoke, carbonMonoxide
        case light, power, fan, airPurifier, humidifier, lock, garageDoor, door, window, blinds, slats
        case security, valve, faucet, irrigation, battery, other
    }

    /// The icon for a device card.
    ///
    /// - A chosen reading picks the icon by what it measures (temperature,
    ///   humidity, contact, motion, and so on). A reading that only says on,
    ///   off, active or a position picks it by the kind of service it came from,
    ///   so a light shows a bulb and a switch the power symbol.
    /// - The battery level, when it is the card's reading, shows a battery.
    /// - With no current reading, the primary service's kind picks the icon in
    ///   its resting state; an unknown kind shows a gauge.
    ///
    /// `powerOn` is the state the card's On/Off toggle shows while a change is
    /// on its way; an On/Off or Active reading then follows it, as its text does.
    public static func icon(for device: Device, primaryService: String?, primaryServiceType: String?,
                            powerOn: Bool? = nil) -> Icon {
        switch PrimaryReading.select(for: device, primaryService: primaryService,
                                     primaryServiceType: primaryServiceType) {
        case .reading(.battery):
            return Icon(symbol: device.battery?.low == true ? "battery.25" : "battery.100", alert: false)
        case .reading(.reading(let reading)):
            let kind = kind(of: reading)
            return Icon(symbol: symbol(kind, open: isOpen(reading, kind: kind),
                                       unlocked: isUnlocked(reading), on: isOn(reading, powerOn: powerOn)),
                        alert: isAlerting(reading, kind: kind))
        case .missing:
            let kind = primaryServiceType.flatMap(serviceKind) ?? .other
            return Icon(symbol: symbol(kind, open: false, unlocked: false, on: nil), alert: false)
        }
    }

    /// The kind a reading stands for: what it measures, or else its service's kind.
    static func kind(of reading: Reading) -> Kind {
        let type = reading.characteristicType
        if HAP.same(type, HAP.currentTemperature) || HAP.same(type, HAP.targetTemperature) { return .temperature }
        if HAP.same(type, HAP.currentRelativeHumidity) { return .humidity }
        if HAP.same(type, HAP.contactSensorState) { return .contact }
        if HAP.same(type, HAP.motionDetected) || HAP.same(type, HAP.occupancyDetected) { return .motion }
        if HAP.same(type, HAP.currentAmbientLightLevel) { return .ambientLight }
        if HAP.same(type, HAP.airQuality) || HAP.same(type, HAP.carbonDioxideLevel)
            || HAP.same(type, HAP.carbonDioxideDetected) || HAP.same(type, HAP.pm25) { return .air }
        if HAP.same(type, HAP.leakDetected) { return .leak }
        if HAP.same(type, HAP.smokeDetected) { return .smoke }
        if HAP.same(type, HAP.carbonMonoxideDetected) || HAP.same(type, HAP.carbonMonoxideLevel) {
            return .carbonMonoxide
        }
        if HAP.same(type, HAP.lockCurrentState) { return .lock }
        if HAP.same(type, HAP.securitySystemCurrentState) { return .security }
        if HAP.same(type, HAP.brightness) { return .light }
        if HAP.same(type, HAP.rotationSpeed) || HAP.same(type, HAP.currentFanState) { return .fan }
        if HAP.same(type, HAP.batteryLevel) { return .battery }
        if HAP.same(type, HAP.currentHeatingCoolingState) { return .temperature }
        return serviceKind(reading.serviceType) ?? .other
    }

    /// The kind of a service, by its HAP type; `nil` for a kind with no icon of its own.
    static func serviceKind(_ serviceType: String) -> Kind? {
        let kinds: [(String, Kind)] = [
            (HAP.thermostat, .temperature), (HAP.temperatureSensor, .temperature),
            (HAP.heaterCooler, .temperature),
            (HAP.humiditySensor, .humidity), (HAP.humidifierDehumidifier, .humidifier),
            (HAP.contactSensor, .contact),
            (HAP.motionSensor, .motion), (HAP.occupancySensor, .motion),
            (HAP.lightSensor, .ambientLight),
            (HAP.airQualitySensor, .air), (HAP.carbonDioxideSensor, .air),
            (HAP.leakSensor, .leak), (HAP.smokeSensor, .smoke), (HAP.carbonMonoxideSensor, .carbonMonoxide),
            (HAP.lightbulb, .light),
            (HAP.switch, .power), (HAP.outlet, .power),
            (HAP.fan, .fan), (HAP.fanV2, .fan), (HAP.airPurifier, .airPurifier),
            (HAP.lockMechanism, .lock),
            (HAP.garageDoorOpener, .garageDoor), (HAP.door, .door), (HAP.window, .window),
            (HAP.windowCovering, .blinds), (HAP.slats, .slats),
            (HAP.securitySystem, .security),
            (HAP.valve, .valve), (HAP.faucet, .faucet), (HAP.irrigationSystem, .irrigation),
            (HAP.batteryService, .battery),
        ]
        return kinds.first { HAP.same($0.0, serviceType) }?.1
    }

    /// The SF Symbol for a kind. `open` picks the open variant of a door,
    /// window, contact or blinds; `unlocked` the open lock; `on` the lit or
    /// unlit bulb of a light whose power is known.
    static func symbol(_ kind: Kind, open: Bool, unlocked: Bool, on: Bool?) -> String {
        switch kind {
        case .temperature: "thermometer.medium"
        case .humidity: "drop.fill"
        case .contact, .door: open ? "door.left.hand.open" : "door.left.hand.closed"
        case .motion: "figure.walk"
        case .ambientLight: "sun.max.fill"
        case .air: "wind"
        case .leak: "water.waves"
        case .smoke, .carbonMonoxide: "flame.fill"
        case .light: on == false ? "lightbulb" : "lightbulb.fill"
        case .power: "power"
        case .fan: "fan.fill"
        case .airPurifier: "air.purifier.fill"
        case .humidifier: "humidifier.fill"
        case .lock: unlocked ? "lock.open.fill" : "lock.fill"
        case .garageDoor: open ? "door.garage.open" : "door.garage.closed"
        case .window: open ? "window.vertical.open" : "window.vertical.closed"
        case .blinds, .slats: open ? "blinds.horizontal.open" : "blinds.horizontal.closed"
        case .security: "lock.shield.fill"
        case .valve, .faucet: "spigot.fill"
        case .irrigation: "sprinkler.and.droplets.fill"
        case .battery: "battery.100"
        case .other: "gauge.medium"
        }
    }

    /// The reading's state, when it has one.
    static func state(of reading: Reading) -> PrimaryReading.State? {
        if case .state(let state) = PrimaryReading.display(reading, locale: Locale(identifier: "en_US")) {
            return state
        }
        return nil
    }

    /// Whether a door, window, contact or covering is not closed. A position
    /// above 0 is open.
    static func isOpen(_ reading: Reading, kind: Kind) -> Bool {
        guard [.contact, .door, .garageDoor, .window, .blinds, .slats].contains(kind) else { return false }
        if HAP.same(reading.characteristicType, HAP.currentPosition), case .number(let position) = reading.value {
            return position > 0
        }
        guard let state = state(of: reading) else { return false }
        return [.open, .opening, .closing, .stopped, .swinging].contains(state)
    }

    /// Whether a lock is unlocked or jammed.
    static func isUnlocked(_ reading: Reading) -> Bool {
        guard HAP.same(reading.characteristicType, HAP.lockCurrentState), let state = state(of: reading) else {
            return false
        }
        return state == .unlocked || state == .jammed
    }

    /// Whether an On/Off or Active reading is on; `nil` for any other reading.
    /// `powerOn` replaces the reading's own value while a toggle change is on its way.
    static func isOn(_ reading: Reading, powerOn: Bool?) -> Bool? {
        let type = reading.characteristicType
        guard HAP.same(type, HAP.on) || HAP.same(type, HAP.active) else { return nil }
        if let powerOn { return powerOn }
        guard let state = state(of: reading) else { return nil }
        return state == .on || state == .active
    }

    /// Whether the reading is a state worth noticing: open, unlocked, jammed,
    /// motion or occupancy, a leak, smoke, carbon monoxide or dioxide, or an alarm.
    static func isAlerting(_ reading: Reading, kind: Kind) -> Bool {
        if isOpen(reading, kind: kind) && kind != .blinds && kind != .slats { return true }
        if isUnlocked(reading) { return true }
        guard let state = state(of: reading) else { return false }
        return [.detected, .leak, .smoke, .carbonMonoxide, .carbonDioxide, .alarmTriggered, .jammed]
            .contains(state)
    }
}
