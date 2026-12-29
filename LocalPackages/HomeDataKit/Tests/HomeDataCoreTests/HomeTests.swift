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
