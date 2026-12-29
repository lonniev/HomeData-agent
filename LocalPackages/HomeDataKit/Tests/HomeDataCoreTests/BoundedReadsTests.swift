import Foundation
import XCTest
@testable import HomeDataCore

final class BoundedReadsTests: XCTestCase {
    let heard = Date(timeIntervalSince1970: 1_798_500_000)

    /// A read like a flaky accessory's: it ignores cancellation and answers
    /// only long after any deadline.
    @Sendable static func hang(_ id: String) async -> Date? {
        await Task { try? await Task.sleep(for: .seconds(30)) }.value
        return Date()
    }

    func elapsed(_ work: () async -> Void) async -> Duration {
        let clock = ContinuousClock()
        let start = clock.now
        await work()
        return clock.now - start
    }

    func testReadsThatAllAnswerReturnAtOnceWithTheirTimes() async {
        let heard = heard
        var answered: [String: Date] = [:]
        let took = await elapsed {
            answered = await BoundedReads.run(["temp", "humidity"], deadline: .seconds(60)) { id in
                heard.addingTimeInterval(id == "temp" ? 1 : 2)
            }
        }
        XCTAssertEqual(answered, ["temp": heard.addingTimeInterval(1), "humidity": heard.addingTimeInterval(2)])
        XCTAssertLessThan(took, .seconds(5), "nothing waits for the deadline once every read has answered")
    }

    func testAtTheDeadlineWhateverAnsweredIsReturnedAndTheHungReadIsLeftOut() async {
        let heard = heard
        var answered: [String: Date] = [:]
        let took = await elapsed {
            answered = await BoundedReads.run(["contact", "flaky"], deadline: .milliseconds(300)) { id in
                id == "flaky" ? await Self.hang(id) : heard
            }
        }
        XCTAssertEqual(answered, ["contact": heard])
        XCTAssertGreaterThanOrEqual(took, .milliseconds(300))
        XCTAssertLessThan(took, .seconds(5), "a hung read never holds the result past the deadline")
    }

    func testWhenEveryReadHangsNothingIsReturnedAtTheDeadline() async {
        var answered: [String: Date] = ["stale": heard]
        let took = await elapsed {
            answered = await BoundedReads.run(["a", "b", "c"], deadline: .milliseconds(300), read: Self.hang)
        }
        XCTAssertEqual(answered, [:])
        XCTAssertLessThan(took, .seconds(5))
    }

    func testAFailedReadIsLeftOutWithoutWaitingForTheDeadline() async {
        let heard = heard
        var answered: [String: Date] = [:]
        let took = await elapsed {
            answered = await BoundedReads.run(["lock", "broken"], deadline: .seconds(60)) { id in
                id == "broken" ? nil : heard
            }
        }
        XCTAssertEqual(answered, ["lock": heard])
        XCTAssertLessThan(took, .seconds(5))
    }

    func testNoReadsReturnNothing() async {
        let answered = await BoundedReads.run(Set<String>(), deadline: .seconds(60)) { _ in Date() }
        XCTAssertEqual(answered, [:])
    }

    func testAnUnansweredDeviceGoesOutUnreachableWithNothingRead() {
        let reading = Reading(service: "Front Door", serviceType: "00000080-0000-1000-8000-0026BB765291",
                              characteristicType: "0000006A-0000-1000-8000-0026BB765291", name: "Contact Sensor State",
                              value: .number(0), format: "uint8", unit: nil, observedAt: heard)
        let device = Device(deviceID: "147663f1-0000-5000-8000-000000000000", accessory: "Front Door", room: "Hall",
                            manufacturer: "Eve", model: "Door", category: "category", reachable: true,
                            battery: Battery(level: 80, low: false, charging: nil), readings: [reading])
        let sent = device.unanswered
        XCTAssertFalse(sent.reachable)
        XCTAssertNil(sent.battery)
        XCTAssertEqual(sent.readings, [])
        XCTAssertEqual([sent.deviceID, sent.accessory, sent.room], [device.deviceID, device.accessory, device.room])
    }
}
