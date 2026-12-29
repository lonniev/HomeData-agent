import Foundation
import XCTest
@testable import HomeDataCore

final class RulesTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_500_000)
    let reader = String(repeating: "ab", count: 32)
    var allowlist: Set<String> { [reader] }

    func wake(from sender: String, kind: UInt16 = HomeDataSpec.wakeKind, age: TimeInterval) -> Wake {
        Wake(id: "9b2e", sender: sender, kind: kind, createdAt: now.addingTimeInterval(-age))
    }

    func testAFreshWakeFromAnAllowlistedReaderIsAccepted() {
        XCTAssertTrue(wake(from: reader, age: 0).isAccepted(allowlist: allowlist, now: now))
        XCTAssertTrue(wake(from: reader, age: 59).isAccepted(allowlist: allowlist, now: now))
    }

    func testAWakeSixtySecondsOldOrOlderIsDropped() {
        XCTAssertFalse(wake(from: reader, age: 60).isAccepted(allowlist: allowlist, now: now))
        XCTAssertFalse(wake(from: reader, age: 3600).isAccepted(allowlist: allowlist, now: now))
    }

    func testAWakeDatedInTheFutureIsDropped() {
        XCTAssertFalse(wake(from: reader, age: -1).isAccepted(allowlist: allowlist, now: now))
    }

    func testAWakeFromAKeyNotOnTheAllowlistIsDropped() {
        let stranger = String(repeating: "cd", count: 32)
        XCTAssertFalse(wake(from: stranger, age: 0).isAccepted(allowlist: allowlist, now: now))
    }

    func testARumorOfAnotherKindIsNotAWake() {
        XCTAssertFalse(wake(from: reader, kind: HomeDataSpec.snapshotKind, age: 0).isAccepted(allowlist: allowlist, now: now))
    }

    func testSnapshotWrapsExpireFiveDaysAfterTheSnapshot() {
        XCTAssertEqual(HomeDataSpec.snapshotExpiry(takenAt: now).timeIntervalSince1970, 1_798_932_000)
    }

    func testBatteryStatesComeFromTheirHAPValues() {
        XCTAssertEqual(Battery(level: 82, statusLowBattery: 0, chargingState: 2), Battery(level: 82, low: false, charging: nil))
        XCTAssertEqual(Battery(level: 9, statusLowBattery: 1, chargingState: 1), Battery(level: 9, low: true, charging: true))
        XCTAssertEqual(Battery(level: nil, statusLowBattery: nil, chargingState: 0), Battery(level: nil, low: false, charging: false))
    }

    func testHomeKitValuesBecomeReadingValuesByTheirFormat() {
        XCTAssertEqual(ReadingValue(homeKitValue: NSNumber(value: 18.4), format: "float"), .number(18.4))
        XCTAssertEqual(ReadingValue(homeKitValue: NSNumber(value: 1), format: "uint8"), .number(1))
        XCTAssertEqual(ReadingValue(homeKitValue: NSNumber(value: 1), format: "bool"), .bool(true))
        XCTAssertEqual(ReadingValue(homeKitValue: "Barn", format: "string"), .string("Barn"))
        XCTAssertEqual(ReadingValue(homeKitValue: Data([1, 2]), format: "tlv8"), .null)
        XCTAssertEqual(ReadingValue(homeKitValue: nil, format: "float"), .null)
    }
}
