import Foundation

extension PrimaryReading {
    /// How a chosen reading reads on a card, in the user's locale.
    public enum Display: Equatable, Sendable {
        /// A measured value with its unit, such as "21.5 °C" or "48%".
        case measurement(String)
        /// A state, such as on, locked or open.
        case state(State)
        /// A value with no known state meaning, as HomeKit gave it.
        case text(String)
    }

    /// The states a card names. The app turns each into a localized word.
    public enum State: Equatable, Sendable {
        case on, off
        case active, inactive
        case locked, unlocked, jammed
        case closed, open, opening, closing, stopped
        case detected, clear
        case leak, dry
        case smoke, noSmoke
        case carbonMonoxide, carbonMonoxideNormal
        case carbonDioxide, carbonDioxideNormal
        case inUse, notInUse
        case heating, cooling
        case idle, blowingAir, purifyingAir, humidifying, dehumidifying
        case airQualityUnknown, excellent, good, fair, inferior, poor
        case armedStay, armedAway, armedNight, disarmed, alarmTriggered
        case fixed, swinging
        case unknown
    }

    /// Formats a chosen reading for `locale`.
    public static func display(_ choice: Choice, locale: Locale = .current) -> Display {
        switch choice {
        case .battery(let level):
            return .measurement(percent(Double(level), locale: locale))
        case .reading(let reading):
            return display(reading, locale: locale)
        }
    }

    static func display(_ reading: Reading, locale: Locale) -> Display {
        let type = reading.characteristicType
        switch reading.value {
        case .null:
            return .text("—")
        case .string(let string):
            return .text(string)
        case .bool(let bool):
            if HAP.same(type, HAP.on) { return .state(bool ? .on : .off) }
            if HAP.same(type, HAP.motionDetected) { return .state(bool ? .detected : .clear) }
            return .state(bool ? .on : .off)
        case .number(let number):
            if let state = state(of: type, Int(number.rounded())) { return .state(state) }
            return .measurement(measurement(number, reading: reading, locale: locale))
        }
    }

    /// The state a discrete HAP value means, or `nil` for a measured value.
    static func state(of type: String, _ value: Int) -> State? {
        func pick(_ states: [Int: State]) -> State { states[value] ?? .unknown }
        if HAP.same(type, HAP.on) { return value != 0 ? .on : .off }
        if HAP.same(type, HAP.active) { return value != 0 ? .active : .inactive }
        if HAP.same(type, HAP.lockCurrentState) {
            return pick([0: .unlocked, 1: .locked, 2: .jammed, 3: .unknown])
        }
        if HAP.same(type, HAP.contactSensorState) { return pick([0: .closed, 1: .open]) }
        if HAP.same(type, HAP.currentDoorState) {
            return pick([0: .open, 1: .closed, 2: .opening, 3: .closing, 4: .stopped])
        }
        if HAP.same(type, HAP.motionDetected) { return value != 0 ? .detected : .clear }
        if HAP.same(type, HAP.occupancyDetected) { return pick([0: .clear, 1: .detected]) }
        if HAP.same(type, HAP.leakDetected) { return pick([0: .dry, 1: .leak]) }
        if HAP.same(type, HAP.smokeDetected) { return pick([0: .noSmoke, 1: .smoke]) }
        if HAP.same(type, HAP.carbonMonoxideDetected) {
            return pick([0: .carbonMonoxideNormal, 1: .carbonMonoxide])
        }
        if HAP.same(type, HAP.carbonDioxideDetected) {
            return pick([0: .carbonDioxideNormal, 1: .carbonDioxide])
        }
        if HAP.same(type, HAP.outletInUse) || HAP.same(type, HAP.inUse) { return pick([0: .notInUse, 1: .inUse]) }
        if HAP.same(type, HAP.currentHeatingCoolingState) { return pick([0: .off, 1: .heating, 2: .cooling]) }
        if HAP.same(type, HAP.currentFanState) { return pick([0: .inactive, 1: .idle, 2: .blowingAir]) }
        if HAP.same(type, HAP.currentAirPurifierState) { return pick([0: .inactive, 1: .idle, 2: .purifyingAir]) }
        if HAP.same(type, HAP.currentHeaterCoolerState) {
            return pick([0: .inactive, 1: .idle, 2: .heating, 3: .cooling])
        }
        if HAP.same(type, HAP.currentHumidifierDehumidifierState) {
            return pick([0: .inactive, 1: .idle, 2: .humidifying, 3: .dehumidifying])
        }
        if HAP.same(type, HAP.airQuality) {
            return pick([0: .airQualityUnknown, 1: .excellent, 2: .good, 3: .fair, 4: .inferior, 5: .poor])
        }
        if HAP.same(type, HAP.securitySystemCurrentState) {
            return pick([0: .armedStay, 1: .armedAway, 2: .armedNight, 3: .disarmed, 4: .alarmTriggered])
        }
        if HAP.same(type, HAP.currentSlatState) { return pick([0: .fixed, 1: .jammed, 2: .swinging]) }
        return nil
    }

    /// A measured value with its unit. HomeKit reports temperatures in Celsius;
    /// they show in the locale's unit. Percentages use the locale's percent form.
    static func measurement(_ number: Double, reading: Reading, locale: Locale) -> String {
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1)).locale(locale)
        if HAP.same(reading.characteristicType, HAP.currentTemperature)
            || HAP.same(reading.characteristicType, HAP.targetTemperature)
            || reading.unit == "°C" || reading.unit == "°F" {
            let unit: UnitTemperature = reading.unit == "°F" ? .fahrenheit : .celsius
            // Only the US customary system shows Fahrenheit; the UK and metric systems show Celsius.
            var value = number
            var symbol = unit == .fahrenheit ? "°F" : "°C"
            if locale.measurementSystem == .us, unit == .celsius {
                value = number * 9 / 5 + 32
                symbol = "°F"
            } else if locale.measurementSystem != .us, unit == .fahrenheit {
                value = (number - 32) * 5 / 9
                symbol = "°C"
            }
            return "\(value.formatted(digits)) \(symbol)"
        }
        if reading.unit == "%" || HAP.same(reading.characteristicType, HAP.currentRelativeHumidity)
            || HAP.same(reading.characteristicType, HAP.batteryLevel) {
            return percent(number, locale: locale)
        }
        let value = number.formatted(digits)
        return [value, reading.unit].compactMap { $0 }.joined(separator: " ")
    }

    /// A percentage given on a 0–100 scale, in the locale's percent form.
    static func percent(_ number: Double, locale: Locale) -> String {
        (number / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}
