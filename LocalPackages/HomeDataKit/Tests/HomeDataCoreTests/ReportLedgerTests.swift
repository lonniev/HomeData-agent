import Foundation
import XCTest
@testable import HomeDataCore

final class ReportLedgerTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_798_500_000)

    func device(_ id: String, _ values: [String: Double], reachable: Bool = true, at: Date? = nil) -> Device {
        Device(deviceID: id, accessory: id, room: "Mudroom", manufacturer: nil, model: nil,
               category: "sensor", reachable: reachable, battery: nil,
               readings: values.sorted { $0.key < $1.key }.map {
                   Reading(service: "Sensor", serviceType: "8A", characteristicType: $0.key, name: $0.key,
                           value: .number($0.value), format: "float", unit: nil, observedAt: at ?? start)
               })
    }

    func report(_ devices: Device..., after seconds: TimeInterval = 0, readers: [String] = ["r"]) -> Snapshot {
        Snapshot(takenAt: start.addingTimeInterval(seconds), home: HomeRef(id: "h", name: "Farmhouse"),
                 owners: ["o"], readers: readers, agent: AgentInfo(version: "1", platform: "macCatalyst"),
                 devices: devices)
    }

    func testADeviceIsReportedOnceThenOnlyWhenAValueChangesWithThePreviousOne() throws {
        var ledger = ReportLedger()
        let first = try XCTUnwrap(ledger.changed(report(device("a", ["temp": 55, "humidity": 40]))))
        XCTAssertEqual(first.devices[0].readings.map(\.previous), [nil, nil])
        let later = start.addingTimeInterval(300)
        XCTAssertNil(ledger.changed(report(device("a", ["temp": 55, "humidity": 40], at: later), after: 300)))
        let second = try XCTUnwrap(ledger.changed(report(device("a", ["temp": 60, "humidity": 40]), after: 600)))
        let temp = try XCTUnwrap(second.devices[0].readings.first { $0.name == "temp" })
        XCTAssertEqual(temp.value, .number(60))
        XCTAssertEqual(temp.previous, .number(55))
        XCTAssertNil(second.devices[0].readings.first { $0.name == "humidity" }?.previous)
        XCTAssertNil(ledger.changed(report(device("a", ["temp": 60, "humidity": 40]), after: 900)))
    }

    func testAMissingAnswerIsNotAChangeAndIsSentAsLastKnown() throws {
        var ledger = ReportLedger()
        _ = ledger.changed(report(device("a", ["temp": 55, "humidity": 40])))
        XCTAssertNil(ledger.changed(report(device("a", ["temp": 55]), after: 300)))
        let next = try XCTUnwrap(ledger.changed(report(device("a", ["temp": 56]), after: 600)))
        XCTAssertEqual(Set(next.devices[0].readings.map(\.name)), ["temp", "humidity"])
    }

    func testADeviceWithNothingToSayAnnouncesItselfOnceThenSpeaksWhenItComesOnline() throws {
        var ledger = ReportLedger()
        XCTAssertNotNil(ledger.changed(report(device("lamp", [:], reachable: false))))
        XCTAssertNil(ledger.changed(report(device("lamp", [:], reachable: false), after: 300)))
        let online = try XCTUnwrap(ledger.changed(report(device("lamp", ["on": 1]), after: 600)))
        XCTAssertTrue(online.devices[0].reachable)
        XCTAssertNotNil(ledger.changed(report(device("lamp", [:], reachable: false), after: 900)), "going offline is a change")
    }

    func testEachPublishRepeatsTheDeviceReportedLongestAgo() {
        var ledger = ReportLedger()
        let (a, b) = (device("a", ["temp": 1]), device("b", ["temp": 2]))
        _ = ledger.changed(report(a))
        _ = ledger.changed(report(b, after: 1))
        XCTAssertEqual(ledger.due(in: report(a, b, after: 10), before: start), [], "both just went out")
        let order = [300.0, 600, 900].map { time in
            ledger.due(in: report(a, b, after: time + 10), before: start.addingTimeInterval(time)).map { $0.devices[0].deviceID }
        }
        XCTAssertEqual(order, [["a"], ["b"], ["a"]])
    }

    func testDevicesUnreportedForHalfADayAllGoOutAndOnesNoLongerIncludedDoNot() {
        var ledger = ReportLedger()
        let all = ["a", "b", "c"].map { device($0, ["temp": 1]) }
        for one in all { _ = ledger.changed(report(one)) }
        let later = HomeDataSpec.reannounceAfter + 60
        let due = ledger.due(in: report(all[0], all[1], after: later), before: start.addingTimeInterval(later - 10))
        XCTAssertEqual(due.map { $0.devices[0].deviceID }, ["a", "b"])
    }

    func testANewReaderGetsEveryDeviceAndAFailedReportIsSentAgain() {
        var ledger = ReportLedger()
        let a = device("a", ["temp": 1])
        _ = ledger.changed(report(a))
        XCTAssertNotNil(ledger.changed(report(a, after: 300, readers: ["r", "s"])))
        XCTAssertNil(ledger.changed(report(a, after: 600, readers: ["r", "s"])))
        ledger.forget("a")
        XCTAssertNotNil(ledger.changed(report(a, after: 900, readers: ["r", "s"])))
    }
}
