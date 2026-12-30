import XCTest
@testable import HomeDataCore

final class DeviceIconTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func hap(_ short: String) -> String { "0000\(short)-0000-1000-8000-0026BB765291" }

    func reading(_ service: String, _ serviceType: String, _ characteristic: String,
                 _ value: ReadingValue, unit: String? = nil) -> Reading {
        Reading(service: service, serviceType: hap(serviceType), characteristicType: hap(characteristic),
                name: characteristic, value: value, format: "", unit: unit, observedAt: now)
    }

    func device(_ readings: [Reading], battery: Battery? = nil, reachable: Bool = true) -> Device {
        Device(deviceID: "d", accessory: "A", room: "R", manufacturer: nil, model: nil, category: "",
               reachable: reachable, battery: battery, readings: readings)
    }

    /// The icon of a device whose primary service is `service`, of type `type`.
    func icon(_ readings: [Reading], _ service: String?, _ type: String?, battery: Battery? = nil,
              reachable: Bool = true, powerOn: Bool? = nil) -> DeviceIcon.Icon {
        DeviceIcon.icon(for: device(readings, battery: battery, reachable: reachable), primaryService: service,
                        primaryServiceType: type.map(hap), powerOn: powerOn)
    }

    func assertIcon(_ icon: DeviceIcon.Icon, _ symbol: String, alert: Bool = false,
                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(icon, DeviceIcon.Icon(symbol: symbol, alert: alert), file: file, line: line)
    }

    // MARK: Measured sensors

    func testTemperatureSensorsAndThermostatsShowAThermometer() {
        assertIcon(icon([reading("Thermostat", "004A", "0011", .number(21.5), unit: "°C")], "Thermostat", "004A"),
                   "thermometer.medium")
        assertIcon(icon([reading("Temperature", "008A", "0011", .number(19), unit: "°C")], "Temperature", "008A"),
                   "thermometer.medium")
        assertIcon(icon([reading("Heater", "00BC", "0011", .number(20), unit: "°C")], "Heater", "00BC"),
                   "thermometer.medium")
        assertIcon(icon([reading("Thermostat", "004A", "000F", .number(1))], "Thermostat", "004A"),
                   "thermometer.medium")
    }

    func testHumidityShowsADrop() {
        assertIcon(icon([reading("Humidity", "0082", "0010", .number(48), unit: "%")], "Humidity", "0082"),
                   "drop.fill")
    }

    func testAThermostatShowingItsHumidityShowsADrop() {
        assertIcon(icon([reading("Thermostat", "004A", "0010", .number(48), unit: "%")], "Thermostat", "004A"),
                   "drop.fill")
    }

    func testAmbientLightShowsTheSun() {
        assertIcon(icon([reading("Light Sensor", "0084", "006B", .number(300), unit: "lux")],
                        "Light Sensor", "0084"), "sun.max.fill")
    }

    func testAirQualityAndCarbonDioxideShowWind() {
        assertIcon(icon([reading("Air Quality", "008D", "0095", .number(2))], "Air Quality", "008D"), "wind")
        assertIcon(icon([reading("CO2", "0097", "0093", .number(600), unit: "ppm")], "CO2", "0097"), "wind")
        assertIcon(icon([reading("CO2", "0097", "0092", .number(0))], "CO2", "0097"), "wind")
        assertIcon(icon([reading("CO2", "0097", "0092", .number(1))], "CO2", "0097"), "wind", alert: true)
    }

    // MARK: Contact, doors and windows

    func testContactClosedAndOpen() {
        assertIcon(icon([reading("Contact", "0080", "006A", .number(0))], "Contact", "0080"),
                   "door.left.hand.closed")
        assertIcon(icon([reading("Contact", "0080", "006A", .number(1))], "Contact", "0080"),
                   "door.left.hand.open", alert: true)
    }

    func testGarageDoorStates() {
        assertIcon(icon([reading("Garage", "0041", "000E", .number(1))], "Garage", "0041"), "door.garage.closed")
        assertIcon(icon([reading("Garage", "0041", "000E", .number(0))], "Garage", "0041"),
                   "door.garage.open", alert: true)
        assertIcon(icon([reading("Garage", "0041", "000E", .number(2))], "Garage", "0041"),
                   "door.garage.open", alert: true)
        assertIcon(icon([reading("Garage", "0041", "000E", .number(3))], "Garage", "0041"),
                   "door.garage.open", alert: true)
    }

    func testDoorAndWindowPositions() {
        assertIcon(icon([reading("Door", "0081", "006D", .number(0), unit: "%")], "Door", "0081"),
                   "door.left.hand.closed")
        assertIcon(icon([reading("Door", "0081", "006D", .number(40), unit: "%")], "Door", "0081"),
                   "door.left.hand.open", alert: true)
        assertIcon(icon([reading("Window", "008B", "006D", .number(0), unit: "%")], "Window", "008B"),
                   "window.vertical.closed")
        assertIcon(icon([reading("Window", "008B", "006D", .number(100), unit: "%")], "Window", "008B"),
                   "window.vertical.open", alert: true)
    }

    func testBlindsAndSlatsOpenWithoutAnAlert() {
        assertIcon(icon([reading("Blinds", "008C", "006D", .number(0), unit: "%")], "Blinds", "008C"),
                   "blinds.horizontal.closed")
        assertIcon(icon([reading("Blinds", "008C", "006D", .number(70), unit: "%")], "Blinds", "008C"),
                   "blinds.horizontal.open")
        assertIcon(icon([reading("Slats", "00B9", "00AA", .number(0))], "Slats", "00B9"),
                   "blinds.horizontal.closed")
        assertIcon(icon([reading("Slats", "00B9", "00AA", .number(2))], "Slats", "00B9"),
                   "blinds.horizontal.open")
    }

    // MARK: Motion, leak, smoke, carbon monoxide

    func testMotionAndOccupancyShowAPersonAndAlertWhenDetected() {
        assertIcon(icon([reading("Motion", "0085", "0022", .bool(false))], "Motion", "0085"), "figure.walk")
        assertIcon(icon([reading("Motion", "0085", "0022", .bool(true))], "Motion", "0085"),
                   "figure.walk", alert: true)
        assertIcon(icon([reading("Occupancy", "0086", "0071", .number(0))], "Occupancy", "0086"), "figure.walk")
        assertIcon(icon([reading("Occupancy", "0086", "0071", .number(1))], "Occupancy", "0086"),
                   "figure.walk", alert: true)
    }

    func testLeakShowsWavesAndAlertsOnALeak() {
        assertIcon(icon([reading("Leak", "0083", "0070", .number(0))], "Leak", "0083"), "water.waves")
        assertIcon(icon([reading("Leak", "0083", "0070", .number(1))], "Leak", "0083"),
                   "water.waves", alert: true)
    }

    func testSmokeAndCarbonMonoxideShowAFlameAndAlertWhenDetected() {
        assertIcon(icon([reading("Smoke", "0087", "0076", .number(0))], "Smoke", "0087"), "flame.fill")
        assertIcon(icon([reading("Smoke", "0087", "0076", .number(1))], "Smoke", "0087"),
                   "flame.fill", alert: true)
        assertIcon(icon([reading("CO", "007F", "0069", .number(0))], "CO", "007F"), "flame.fill")
        assertIcon(icon([reading("CO", "007F", "0069", .number(1))], "CO", "007F"), "flame.fill", alert: true)
    }

    // MARK: Locks and security

    func testLockStates() {
        assertIcon(icon([reading("Lock", "0045", "001D", .number(1))], "Lock", "0045"), "lock.fill")
        assertIcon(icon([reading("Lock", "0045", "001D", .number(0))], "Lock", "0045"),
                   "lock.open.fill", alert: true)
        assertIcon(icon([reading("Lock", "0045", "001D", .number(2))], "Lock", "0045"),
                   "lock.open.fill", alert: true)
        assertIcon(icon([reading("Lock", "0045", "001D", .number(3))], "Lock", "0045"), "lock.fill")
    }

    func testSecuritySystemShowsAShieldAndAlertsWhenTriggered() {
        assertIcon(icon([reading("Security", "007E", "0066", .number(1))], "Security", "007E"), "lock.shield.fill")
        assertIcon(icon([reading("Security", "007E", "0066", .number(3))], "Security", "007E"), "lock.shield.fill")
        assertIcon(icon([reading("Security", "007E", "0066", .number(4))], "Security", "007E"),
                   "lock.shield.fill", alert: true)
    }

    // MARK: Lights, switches, outlets, fans and other powered devices

    func testLightShowsALitOrUnlitBulb() {
        assertIcon(icon([reading("Light", "0043", "0025", .bool(true))], "Light", "0043"), "lightbulb.fill")
        assertIcon(icon([reading("Light", "0043", "0025", .bool(false))], "Light", "0043"), "lightbulb")
        assertIcon(icon([reading("Light", "0043", "0008", .number(60), unit: "%")], "Light", "0043"),
                   "lightbulb.fill")
    }

    func testLightFollowsTheToggleWhileAChangeIsOnItsWay() {
        let off = [reading("Light", "0043", "0025", .bool(false))]
        assertIcon(icon(off, "Light", "0043", powerOn: true), "lightbulb.fill")
        let on = [reading("Light", "0043", "0025", .bool(true))]
        assertIcon(icon(on, "Light", "0043", powerOn: false), "lightbulb")
    }

    func testSwitchesAndOutletsShowPower() {
        assertIcon(icon([reading("Switch", "0049", "0025", .bool(true))], "Switch", "0049"), "power")
        assertIcon(icon([reading("Outlet", "0047", "0025", .bool(false))], "Outlet", "0047"), "power")
        assertIcon(icon([reading("Outlet", "0047", "0026", .number(1))], "Outlet", "0047"), "power")
    }

    func testFansPurifiersAndHumidifiers() {
        assertIcon(icon([reading("Fan", "0040", "0025", .bool(true))], "Fan", "0040"), "fan.fill")
        assertIcon(icon([reading("Fan", "00B7", "00B0", .number(1))], "Fan", "00B7"), "fan.fill")
        assertIcon(icon([reading("Fan", "00B7", "0029", .number(50), unit: "%")], "Fan", "00B7"), "fan.fill")
        assertIcon(icon([reading("Purifier", "00BB", "00B0", .number(1))], "Purifier", "00BB"), "air.purifier.fill")
        assertIcon(icon([reading("Humidifier", "00BD", "00B0", .number(1))], "Humidifier", "00BD"),
                   "humidifier.fill")
        assertIcon(icon([reading("Humidifier", "00BD", "0010", .number(45), unit: "%")], "Humidifier", "00BD"),
                   "drop.fill")
    }

    func testValvesFaucetsAndIrrigation() {
        assertIcon(icon([reading("Valve", "00D0", "00B0", .number(1))], "Valve", "00D0"), "spigot.fill")
        assertIcon(icon([reading("Faucet", "00D7", "00B0", .number(0))], "Faucet", "00D7"), "spigot.fill")
        assertIcon(icon([reading("Irrigation", "00CF", "00B0", .number(1))], "Irrigation", "00CF"),
                   "sprinkler.and.droplets.fill")
    }

    // MARK: Battery, missing readings and fallback

    func testBatteryLevelAsTheReadingShowsABattery() {
        assertIcon(icon([], "Battery", "0096", battery: Battery(level: 80, low: false, charging: nil)),
                   "battery.100")
        assertIcon(icon([], "Battery", "0096", battery: Battery(level: 12, low: true, charging: nil)),
                   "battery.25")
    }

    func testNoCurrentReadingUsesThePrimaryServiceKindAtRest() {
        assertIcon(icon([], "Lock", "0045", reachable: false), "lock.fill")
        assertIcon(icon([], "Contact", "0080"), "door.left.hand.closed")
        assertIcon(icon([], "Garage", "0041"), "door.garage.closed")
        assertIcon(icon([], "Light", "0043"), "lightbulb.fill")
        assertIcon(icon([reading("Thermostat", "004A", "0011", .null)], "Thermostat", "004A"),
                   "thermometer.medium")
    }

    func testUnknownKindsAndNoPrimaryServiceShowAGauge() {
        assertIcon(icon([], nil, nil), "gauge.medium")
        assertIcon(icon([], "Custom", "1234"), "gauge.medium")
        assertIcon(icon([reading("Custom", "1234", "9999", .string("hello"))], "Custom", "1234"), "gauge.medium")
    }

    func testTheReadingOfAnotherServicePicksTheIconWhenThePrimaryHasNothingCurrent() {
        assertIcon(icon([reading("Motion", "0085", "0022", .bool(true))], "Thermostat", "004A"),
                   "figure.walk", alert: true)
    }

    func testServiceTypesMatchWhateverTheirCase() {
        let upper = Reading(service: "Lock", serviceType: hap("0045").uppercased(),
                            characteristicType: hap("001D").uppercased(), name: "", value: .number(0),
                            format: "", unit: nil, observedAt: now)
        assertIcon(DeviceIcon.icon(for: device([upper]), primaryService: "Lock",
                                   primaryServiceType: hap("0045").uppercased()),
                   "lock.open.fill", alert: true)
    }
}
