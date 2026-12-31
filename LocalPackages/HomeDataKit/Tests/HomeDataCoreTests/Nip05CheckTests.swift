
import Foundation
import XCTest
@testable import HomeDataCore

final class Nip05CheckTests: XCTestCase {
    let mac = "c826b569439ca91c05817e089e8ef4238e1efd7998b8a7578517b5eddda64914"
    let ipad = "ad42dab64dc193c7f53e0719f2ac800a03d034edffb4b6ace3ba1037f9f5b2b5"
    let identifier = Nip05Identifier(name: "home-data-agent", domain: "tollbooth-dpyc.org")

    func check(_ json: String) -> Nip05Check {
        Nip05Check.check(identifier: identifier, hex: mac, document: Data(json.utf8))
    }

    func testANameListedForThisKeyIsVerified() {
        XCTAssertEqual(check("{\"names\": {\"home-data-agent\": \"\(mac)\"}}"), .verified)
    }

    func testANameListedForAnotherDevicesKeyIsOtherKey() {
        XCTAssertEqual(check("{\"names\": {\"home-data-agent\": \"\(ipad)\"}}"), .otherKey)
    }

    func testTheNameIsMatchedWithoutRegardToCase() {
        XCTAssertEqual(check("{\"names\": {\"Home-Data-Agent\": \"\(mac.uppercased())\"}}"), .verified)
    }

    func testANameTheDomainDoesNotListIsUnlisted() {
        XCTAssertEqual(check("{\"names\": {\"home-data\": \"\(mac)\"}}"), .unlisted)
    }

    func testADocumentThatIsNotNip05IsUnreachable() {
        XCTAssertEqual(check("<html>not found</html>"), .unreachable)
    }
}
