import Foundation
import XCTest
@testable import HomeDataCore

final class ObservationsTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_587_675) // 2026-12-29T23:41:15Z

    func testAValueThatNeverArrivedIsNotPublished() {
        let seen = Observations<String>()
        XCTAssertNil(seen.observedAt("temp", now: now, notifying: true))
        XCTAssertNil(seen.observedAt("temp", now: now, notifying: false))
    }

    func testAnArrivalWithinTheFreshnessWindowIsPublishedWithItsOwnTime() {
        var seen = Observations<String>()
        let late = now.addingTimeInterval(-HomeDataSpec.readingFreshness + 1)
        seen.record("temp", at: late)
        XCTAssertEqual(seen.observedAt("temp", now: now, notifying: false), late,
                       "a late answer from the last snapshot's reads counts, stamped when it arrived")
    }

    func testAnOldArrivalNothingKeepsCurrentIsLeftOut() {
        var seen = Observations<String>()
        seen.record("temp", at: now.addingTimeInterval(-HomeDataSpec.readingFreshness - 1))
        XCTAssertNil(seen.observedAt("temp", now: now, notifying: false))
    }

    func testANotifyingCharacteristicKeepsItsLastValueHoweverOld() {
        var seen = Observations<String>()
        let hoursAgo = now.addingTimeInterval(-6 * 60 * 60)
        seen.record("contact", at: hoursAgo)
        XCTAssertEqual(seen.observedAt("contact", now: now, notifying: true), hoursAgo,
                       "HomeKit would have notified a change, so the value is current; observed_at stays honest")
    }

    func testAnOlderArrivalNeverReplacesANewerOne() {
        var seen = Observations<String>()
        seen.record("temp", at: now)
        seen.record("temp", at: now.addingTimeInterval(-60))
        XCTAssertEqual(seen.observedAt("temp", now: now, notifying: false), now)
    }

    /// The 2026-12-29 Mac mini snapshot: 31 devices, not one reading, because
    /// HomeKit refused every read from the app in the background.
    func testTheDashboardLineNamesBackgroundRefusals() {
        let tally = ReadTally(asked: 214, answered: 12, refused: [80: 190], published: 31)
        XCTAssertTrue(tally.refusedInBackground)
        XCTAssertEqual(tally.waiting, 12)
        XCTAssertEqual(tally.summary,
                       "12 of 214 reads answered · 190 refused (HomeKit error 80) · 12 late · 31 values published")
    }

    func testAHealthyTallyIsShort() {
        let tally = ReadTally(asked: 3, answered: 3, refused: [:], published: 1)
        XCTAssertFalse(tally.refusedInBackground)
        XCTAssertEqual(tally.summary, "3 of 3 reads answered · 1 value published")
    }
}
