import Foundation
import XCTest
@testable import HomeDataCore

final class HomeRefTests: XCTestCase {
    func testEncodesAsAnObjectWithIDAndName() throws {
        let data = try JSONEncoder().encode(HomeRef(id: "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", name: "Farmhouse"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(object, ["id": "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", "name": "Farmhouse"])
    }

    func testEarlierBareNameDecodesWithNoID() throws {
        let home = try JSONDecoder().decode(HomeRef.self, from: Data(#""Farmhouse""#.utf8))
        XCTAssertEqual(home, HomeRef(id: nil, name: "Farmhouse"))
    }

    func testMissingIDEncodesAsNull() throws {
        let json = String(decoding: try JSONEncoder().encode(HomeRef(id: nil, name: "Farmhouse")), as: UTF8.self)
        XCTAssertTrue(json.contains(#""id":null"#), json)
        XCTAssertEqual(try JSONDecoder().decode(HomeRef.self, from: Data(json.utf8)), HomeRef(id: nil, name: "Farmhouse"))
    }
}

final class HomeIDsTests: XCTestCase {
    /// A device's mint that hands out the given ids in order.
    private func minter(_ ids: [String]) -> () -> String {
        var remaining = ids
        return { remaining.removeFirst() }
    }

    func testFirstDeviceMintsAndShares() {
        var ids = HomeIDs()
        XCTAssertEqual(ids.id(forHomeNamed: "Farmhouse", homeKitID: "mac-1", mint: minter(["b"])), "b")
        XCTAssertEqual(ids.shared, ["Farmhouse": "b"])
        XCTAssertEqual(ids.local, ["mac-1": "b"])
    }

    func testSecondDeviceAdoptsTheSharedIDDespiteItsOwnHomeKitID() {
        var mac = HomeIDs()
        let id = mac.id(forHomeNamed: "Farmhouse", homeKitID: "mac-1", mint: minter(["b"]))
        var ipad = HomeIDs()
        ipad.adopt(mac.shared)
        XCTAssertEqual(ipad.id(forHomeNamed: "Farmhouse", homeKitID: "ipad-9", mint: { XCTFail("minted"); return "x" }), id)
    }

    func testSimultaneousMintsSettleOnTheSmallestIDOnBothDevices() {
        var mac = HomeIDs()
        var ipad = HomeIDs()
        _ = mac.id(forHomeNamed: "Farmhouse", homeKitID: "mac-1", mint: minter(["d"]))
        _ = ipad.id(forHomeNamed: "Farmhouse", homeKitID: "ipad-9", mint: minter(["a"]))
        mac.adopt(ipad.shared)
        ipad.adopt(mac.shared)
        XCTAssertEqual(mac.id(forHomeNamed: "Farmhouse", homeKitID: "mac-1"), "a")
        XCTAssertEqual(ipad.id(forHomeNamed: "Farmhouse", homeKitID: "ipad-9"), "a")
        XCTAssertEqual(mac.shared, ipad.shared)
        XCTAssertEqual(mac.local, ["mac-1": "a"])
    }

    func testAdoptingKeepsOtherHomes() {
        var ids = HomeIDs(shared: ["Farmhouse": "c"])
        ids.adopt(["Cabin": "e", "Farmhouse": "f"])
        XCTAssertEqual(ids.shared, ["Farmhouse": "c", "Cabin": "e"])
    }

    func testRenameKeepsTheID() {
        var ids = HomeIDs()
        let id = ids.id(forHomeNamed: "Farmhouse", homeKitID: "mac-1", mint: minter(["b"]))
        XCTAssertEqual(ids.id(forHomeNamed: "Old Farm", homeKitID: "mac-1", mint: { XCTFail("minted"); return "x" }), id)
        XCTAssertEqual(ids.shared["Old Farm"], id)
    }

    func testEachHomeGetsItsOwnID() {
        var ids = HomeIDs()
        let mint = minter(["b", "c"])
        XCTAssertEqual(ids.id(forHomeNamed: "Farmhouse", homeKitID: "h1", mint: mint), "b")
        XCTAssertEqual(ids.id(forHomeNamed: "Cabin", homeKitID: "h2", mint: mint), "c")
    }

    func testDefaultMintIsALowercaseUUID() {
        var ids = HomeIDs()
        let id = ids.id(forHomeNamed: "Farmhouse", homeKitID: "h1")
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(id, id.lowercased())
    }

    func testRoundTripsThroughJSON() throws {
        var ids = HomeIDs()
        _ = ids.id(forHomeNamed: "Farmhouse", homeKitID: "h1", mint: minter(["b"]))
        XCTAssertEqual(try JSONDecoder().decode(HomeIDs.self, from: JSONEncoder().encode(ids)), ids)
    }
}

final class HomeNameKeyTests: XCTestCase {
    func testCurlyAndStraightApostrophesMatch() {
        XCTAssertEqual(HomeName.key("Nadie And Lonnie\u{2019}s Home"), HomeName.key("Nadie And Lonnie's Home"))
        XCTAssertEqual(HomeName.key("Nadie And Lonnie\u{2018}s Home"), "nadie and lonnie's home")
        XCTAssertEqual(HomeName.key("Nadie And Lonnie\u{02BC}s Home"), "nadie and lonnie's home")
    }

    func testCaseSpacingAndCompatibilityFormsMatch() {
        XCTAssertEqual(HomeName.key("  Nadie   And Lonnie\u{2019}s Home \n"), "nadie and lonnie's home")
        XCTAssertEqual(HomeName.key("NADIE AND LONNIE'S HOME"), "nadie and lonnie's home")
        XCTAssertEqual(HomeName.key("Nadie\u{00A0}And Lonnie's Home"), "nadie and lonnie's home")
    }

    func testDifferentNamesStayDifferent() {
        XCTAssertNotEqual(HomeName.key("Nadie And Lonnie's Home"), HomeName.key("Nadie And Lonnie's Cabin"))
    }
}

final class HomeIDSpellingTests: XCTestCase {
    private let curly = "Nadie And Lonnie\u{2019}s Home"
    private let straight = "Nadie And Lonnie's Home"
    private let mac = "2b7723d4-1905-44b2-b7fa-a91fd2a40330"
    private let ipad = "7f2a6ed8-a594-4908-b65d-16221cce8f8c"

    func testASecondSpellingAdoptsTheSharedID() {
        var ids = HomeIDs(shared: [curly: mac])
        XCTAssertEqual(ids.id(forHomeNamed: straight, homeKitID: "ipad-1", mint: { XCTFail("minted"); return "x" }), mac)
        XCTAssertEqual(ids.shared, [curly: mac, straight: mac])
    }

    func testTwoSpellingsAlreadyMintedSettleOnTheSmallestIDOnBothDevices() {
        // The Mac minted under the curly name, the iPad under the straight one.
        var macIDs = HomeIDs()
        XCTAssertEqual(macIDs.id(forHomeNamed: curly, homeKitID: "mac-1", mint: { mac }), mac)
        var ipadIDs = HomeIDs()
        XCTAssertEqual(ipadIDs.id(forHomeNamed: straight, homeKitID: "ipad-1", mint: { ipad }), ipad)

        let union = macIDs.shared.merging(ipadIDs.shared) { a, _ in a }
        macIDs.adopt(union)
        ipadIDs.adopt(union)
        XCTAssertEqual(macIDs.id(forHomeNamed: curly, homeKitID: "mac-1"), mac)
        XCTAssertEqual(ipadIDs.id(forHomeNamed: straight, homeKitID: "ipad-1"), mac)
        XCTAssertEqual(macIDs.shared, [curly: mac, straight: mac])
        XCTAssertEqual(macIDs.shared, ipadIDs.shared)
        XCTAssertEqual(ipadIDs.local, ["ipad-1": mac])
    }

    func testTheSmallestIDWinsEvenWhenItIsTheOtherSpelling() {
        var ids = HomeIDs(shared: [curly: ipad, straight: mac], local: ["mac-1": ipad])
        ids.adopt([:])
        XCTAssertEqual(ids.id(forHomeNamed: curly, homeKitID: "mac-1"), mac)
        XCTAssertEqual(ids.local, ["mac-1": mac])
    }

    func testSettlingLeavesOtherHomesAlone() {
        var ids = HomeIDs(shared: [curly: ipad, straight: mac, "Cabin": "f"], local: ["h2": "f"])
        ids.adopt([:])
        XCTAssertEqual(ids.shared["Cabin"], "f")
        XCTAssertEqual(ids.local, ["h2": "f"])
    }

    func testRenameStillKeepsTheIDWhenSpellingsDiffer() {
        var ids = HomeIDs()
        let id = ids.id(forHomeNamed: curly, homeKitID: "mac-1", mint: { mac })
        XCTAssertEqual(ids.id(forHomeNamed: "Old Farm", homeKitID: "mac-1", mint: { XCTFail("minted"); return "x" }), id)
    }

    func testSupersededIDsNameTheEarlierIDOfThisHome() {
        let ids = HomeIDs(shared: [curly: mac, straight: ipad, "Cabin": "a"], local: ["ipad-1": ipad])
        XCTAssertEqual(ids.supersededIDs(forHomeNamed: straight, homeKitID: "ipad-1", canonical: mac), [ipad])
    }

    func testPublisherElectionSeesBothDevicesOnceTheyShareTheID() {
        let now = Date()
        let macDevice = AgentDevice(id: "mac", name: "Mac mini", kind: .mac, homeIDs: [mac], lastSeen: now)
        let split = AgentDevice(id: "ipad", name: "iPad", kind: .iPad, homeIDs: [ipad], lastSeen: now)
        XCTAssertEqual(PublisherElection.publisher(ofHome: ipad, devices: [macDevice, split], choice: nil), "ipad")
        let joined = AgentDevice(id: "ipad", name: "iPad", kind: .iPad, homeIDs: [mac], lastSeen: now)
        XCTAssertEqual(PublisherElection.publisher(ofHome: mac, devices: [macDevice, joined], choice: nil), "mac")
    }

    func testLocationKeyFollowsTheSettledID() {
        var ipadIDs = HomeIDs(shared: [curly: mac, straight: ipad], local: ["ipad-1": ipad])
        let id = ipadIDs.id(forHomeNamed: straight, homeKitID: "ipad-1")
        XCTAssertEqual(HomeLocationSync.key(homeID: id), "homeLocation.\(mac)")
    }
}
