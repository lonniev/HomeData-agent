import XCTest
@testable import HomeDataCore

final class PrimaryReadingTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func hap(_ short: String) -> String { "0000\(short)-0000-1000-8000-0026BB765291" }

    func reading(_ service: String, _ serviceType: String, _ characteristic: String,
                 _ value: ReadingValue, unit: String? = nil) -> Reading {
        Reading(service: service, serviceType: hap(serviceType), characteristicType: hap(characteristic),
                name: characteristic, value: value, format: "", unit: unit, observedAt: now)
    }

    func device(_ readings: [Reading], battery: Int? = nil, reachable: Bool = true) -> Device {
        Device(deviceID: "d", accessory: "A", room: "R", manufacturer: nil, model: nil, category: "",
               reachable: reachable, battery: battery.map { Battery(level: $0, low: false, charging: nil) },
               readings: readings)
    }

    func chosen(_ device: Device, _ service: String?, _ type: String?) -> PrimaryReading.Choice? {
        if case .reading(let choice) = PrimaryReading.select(for: device, primaryService: service,
                                                             primaryServiceType: type.map(hap)) {
            return choice
        }
        return nil
    }

    func testThermostatShowsItsCurrentTemperatureNotItsTarget() {
        let d = device([
            reading("Thermostat", "004A", "0035", .number(22), unit: "°C"),
            reading("Thermostat", "004A", "0010", .number(40), unit: "%"),
            reading("Thermostat", "004A", "0011", .number(21.5), unit: "°C"),
        ])
        XCTAssertEqual(chosen(d, "Thermostat", "004A"),
                       .reading(reading("Thermostat", "004A", "0011", .number(21.5), unit: "°C")))
    }

    func testLightShowsOnRatherThanBrightness() {
        let d = device([
            reading("Light", "0043", "0008", .number(70), unit: "%"),
            reading("Light", "0043", "0025", .bool(true)),
        ])
        XCTAssertEqual(chosen(d, "Light", "0043"), .reading(reading("Light", "0043", "0025", .bool(true))))
    }

    func testPrimaryServiceWinsOverAnotherServicesReading() {
        let d = device([
            reading("Humidity", "0082", "0010", .number(55), unit: "%"),
            reading("Lock", "0045", "001D", .number(1)),
        ])
        XCTAssertEqual(chosen(d, "Lock", "0045"), .reading(reading("Lock", "0045", "001D", .number(1))))
    }

    func testFallsBackToAnotherServiceWhenThePrimaryHasNothingCurrent() {
        let d = device([reading("Motion", "0085", "0022", .bool(false))])
        XCTAssertEqual(chosen(d, "Thermostat", "004A"), .reading(reading("Motion", "0085", "0022", .bool(false))))
    }

    func testUnknownPrimaryServiceUsesTheGeneralOrder() {
        let d = device([
            reading("Custom", "00F1", "0035", .number(19), unit: "°C"),
            reading("Custom", "00F1", "0010", .number(45), unit: "%"),
        ])
        XCTAssertEqual(chosen(d, "Custom", "00F1"),
                       .reading(reading("Custom", "00F1", "0010", .number(45), unit: "%")))
    }

    func testUnknownPrimaryReadingStillShowsRatherThanNothing() {
        let custom = reading("Custom", "00F1", "00F2", .number(7))
        XCTAssertEqual(chosen(device([custom]), "Custom", "00F1"), .reading(custom))
    }

    func testServiceWithTheSameNameButAnotherTypeIsNotPrimary() {
        let other = reading("Sensor", "008A", "0011", .number(20), unit: "°C")
        let contact = reading("Sensor", "0080", "006A", .number(1))
        XCTAssertEqual(chosen(device([other, contact]), "Sensor", "0080"), .reading(contact))
    }

    func testBatteryOnlyWhenNoBetterReadingExists() {
        XCTAssertEqual(chosen(device([], battery: 64), nil, nil), .battery(level: 64))
        let humidity = reading("Humidity", "0082", "0010", .number(50), unit: "%")
        XCTAssertEqual(chosen(device([humidity], battery: 64), "Humidity", "0082"), .reading(humidity))
    }

    func testNullValuesAreNotChosen() {
        let d = device([reading("Lock", "0045", "001D", .null)], battery: 30)
        XCTAssertEqual(chosen(d, "Lock", "0045"), .battery(level: 30))
    }

    func testNoCurrentValueIsUnreachableOrStale() {
        XCTAssertEqual(PrimaryReading.select(for: device([], reachable: false), primaryService: nil,
                                             primaryServiceType: nil), .missing(.unreachable))
        XCTAssertEqual(PrimaryReading.select(for: device([], reachable: true), primaryService: nil,
                                             primaryServiceType: nil), .missing(.stale))
    }

    func testNoPrimaryServiceStillPicksTheBestReading() {
        let d = device([
            reading("Switch", "0049", "0025", .bool(false)),
            reading("Temp", "008A", "0011", .number(18), unit: "°C"),
        ])
        XCTAssertEqual(chosen(d, nil, nil), .reading(reading("Temp", "008A", "0011", .number(18), unit: "°C")))
    }

    // MARK: Display

    let us = Locale(identifier: "en_US")
    let de = Locale(identifier: "de_DE")

    func shown(_ r: Reading, _ locale: Locale) -> PrimaryReading.Display {
        PrimaryReading.display(.reading(r), locale: locale)
    }

    func testTemperatureShowsInTheLocalesUnit() {
        let t = reading("Temp", "008A", "0011", .number(21.5), unit: "°C")
        XCTAssertEqual(shown(t, us), .measurement("70.7 °F"))
        XCTAssertEqual(shown(t, de), .measurement("21,5 °C"))
    }

    func testPercentagesUseTheLocale() {
        let h = reading("Humidity", "0082", "0010", .number(48), unit: "%")
        XCTAssertEqual(shown(h, us), .measurement("48%"))
        XCTAssertEqual(shown(h, de), .measurement("48\u{00A0}%"))
        XCTAssertEqual(PrimaryReading.display(.battery(level: 64), locale: us), .measurement("64%"))
    }

    func testOtherMeasurementsKeepTheirUnit() {
        XCTAssertEqual(shown(reading("Light", "0084", "006B", .number(320), unit: "lx"), us), .measurement("320 lx"))
    }

    func testDiscreteStatesAreNamed() {
        XCTAssertEqual(shown(reading("Light", "0043", "0025", .bool(true)), us), .state(.on))
        XCTAssertEqual(shown(reading("Fan", "00B7", "00B0", .number(0)), us), .state(.inactive))
        XCTAssertEqual(shown(reading("Lock", "0045", "001D", .number(1)), us), .state(.locked))
        XCTAssertEqual(shown(reading("Lock", "0045", "001D", .number(2)), us), .state(.jammed))
        XCTAssertEqual(shown(reading("Contact", "0080", "006A", .number(0)), us), .state(.closed))
        XCTAssertEqual(shown(reading("Contact", "0080", "006A", .number(1)), us), .state(.open))
        XCTAssertEqual(shown(reading("Garage", "0041", "000E", .number(3)), us), .state(.closing))
        XCTAssertEqual(shown(reading("Motion", "0085", "0022", .bool(false)), us), .state(.clear))
        XCTAssertEqual(shown(reading("Leak", "0083", "0070", .number(1)), us), .state(.leak))
        XCTAssertEqual(shown(reading("Air", "008D", "0095", .number(2)), us), .state(.good))
        XCTAssertEqual(shown(reading("Lock", "0045", "001D", .number(9)), us), .state(.unknown))
    }
}
