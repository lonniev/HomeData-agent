import XCTest
@testable import HomeDataCore

final class ActivityLogTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_782_600)

    private func batch(accepted: Int = 0, _ refusals: [String: Int] = [:]) -> RelayBatch {
        var batch = RelayBatch()
        for _ in 0..<accepted { batch.add(refusal: nil) }
        for (reason, count) in refusals { for _ in 0..<count { batch.add(refusal: reason) } }
        return batch
    }

    func testRepeatsFoldIntoOneEntryWithFirstAndLastTimes() {
        var log = ActivityLog<RelayBatch>()
        for minute in 0..<12 {
            log.record(batch(["blocked: no": 30 - minute % 2]), at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries[0].count, 12)
        XCTAssertEqual(log.entries[0].first, start)
        XCTAssertEqual(log.entries[0].last, start.addingTimeInterval(660))
        XCTAssertEqual(log.entries[0].event.title, "0 of 29 accepted")
        XCTAssertEqual(log.entries[0].event.repeatedTitle, "Refused")
    }

    func testADifferentEventStartsANewEntryOnTop() {
        var log = ActivityLog<RelayBatch>()
        log.record(batch(accepted: 30), at: start)
        log.record(batch(["blocked: no": 30]), at: start)
        log.record(batch(["rate-limited: slow down": 30]), at: start)
        log.record(batch(accepted: 30), at: start)
        XCTAssertEqual(log.entries.map(\.event.repeatedTitle), ["Accepted", "Refused", "Refused", "Accepted"])
        XCTAssertEqual(Set(log.entries.map(\.id)).count, 4)
    }

    func testKeepsTheLatestHundred() {
        var log = ActivityLog<DeviceActivity>()
        for second in 0..<130 {
            log.record(.switched(on: true, reported: true, accepted: 1, total: Double(second)), at: start)
        }
        XCTAssertEqual(log.entries.count, 100)
        XCTAssertEqual(log.entries.first?.event.title, "On, confirmed in 129.0 s")
        XCTAssertEqual(log.entries.last?.event.title, "On, confirmed in 30.0 s")
    }

    func testPartialBatchesFoldOnlyWhenEqual() {
        XCTAssertTrue(batch(accepted: 20, ["a": 10]).repeats(batch(accepted: 20, ["a": 10])))
        XCTAssertFalse(batch(accepted: 20, ["a": 10]).repeats(batch(accepted: 5, ["a": 25])))
        XCTAssertFalse(batch(["a": 30]).repeats(batch(accepted: 5, ["a": 25])))
    }

    func testReasonsThatDifferOnlyInNumbersFold() {
        XCTAssertTrue(batch(["rate-limited: retry in 12 s": 3]).repeats(batch(["rate-limited: retry in 9 s": 3])))
    }

    func testBatchNamesItsReasonsMostCommonFirst() {
        XCTAssertNil(batch(accepted: 3).detail)
        XCTAssertEqual(batch(["blocked: no": 3]).detail, "blocked: no")
        XCTAssertEqual(batch(accepted: 1, ["b": 2, "a": 2, "c": 5]).detail, "5 × c\n2 × a\n2 × b")
    }

    func testSwitchWording() {
        let confirmed = DeviceActivity.switched(on: true, reported: true, accepted: 4.04, total: 4.2)
        XCTAssertEqual(confirmed.title, "On, confirmed in 4.2 s")
        XCTAssertEqual(confirmed.detail, "Device accepted it in 4.0 s")
        XCTAssertEqual(DeviceActivity.switched(on: false, reported: nil, accepted: 1, total: 11).title, "Off, not confirmed")
        XCTAssertEqual(DeviceActivity.switched(on: false, reported: true, accepted: 1, total: 1).title,
                       "Off, but it still reports On")
        XCTAssertEqual(DeviceActivity.switchFailed(on: true, reason: "x", after: 10).title, "On failed after 10.0 s")
        XCTAssertFalse(confirmed.repeats(confirmed), "each change keeps its own timing")
    }

    func testReadProblems() throws {
        XCTAssertNil(ReadProblem(asked: 5, late: 0, refused: [:]))
        let late = DeviceActivity.readProblem(try XCTUnwrap(ReadProblem(asked: 14, late: 3, refused: [:])))
        let refused = DeviceActivity.readProblem(try XCTUnwrap(ReadProblem(asked: 14, late: 0, refused: [80: 14])))
        XCTAssertEqual(late.title, "Read timed out")
        XCTAssertEqual(late.detail, "3 of 14 reads late")
        XCTAssertEqual(refused.title, "Read refused")
        XCTAssertEqual(refused.detail, "14 of 14 refused (app in background)")
        XCTAssertTrue(late.repeats(.readProblem(try XCTUnwrap(ReadProblem(asked: 14, late: 9, refused: [:])))))
        XCTAssertFalse(late.repeats(refused))
    }
}
