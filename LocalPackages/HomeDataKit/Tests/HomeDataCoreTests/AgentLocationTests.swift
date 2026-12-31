import Foundation
import XCTest
@testable import HomeDataCore

final class AgentLocationTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_798_496_467)

    func testCityRoundsToATenthOfADegree() throws {
        let city = try XCTUnwrap(AgentLocation.shared(lat: 44.26012, lon: -72.57539, place: "Montpelier, VT",
                                                      at: at, precision: .city))
        XCTAssertEqual(city.lat, 44.3, accuracy: 1e-9)
        XCTAssertEqual(city.lon, -72.6, accuracy: 1e-9)
        XCTAssertEqual(city.precision, .city)
        XCTAssertEqual(city.place, "Montpelier, VT")
        XCTAssertEqual(city.at, at)
    }

    func testExactKeepsFiveDecimals() throws {
        let exact = try XCTUnwrap(AgentLocation.shared(lat: 44.260123456, lon: -72.575391234, place: nil,
                                                       at: at, precision: .exact))
        XCTAssertEqual(exact.lat, 44.26012, accuracy: 1e-9)
        XCTAssertEqual(exact.lon, -72.57539, accuracy: 1e-9)
    }

    func testOffSharesNothing() {
        XCTAssertNil(AgentLocation.shared(lat: 44.26, lon: -72.57, place: "Montpelier, VT", at: at, precision: .off))
    }

    func testLocatesAtMostHourly() {
        XCTAssertTrue(AgentLocation.isDue(lastLocated: nil, now: at))
        XCTAssertFalse(AgentLocation.isDue(lastLocated: at, now: at.addingTimeInterval(59 * 60)))
        XCTAssertTrue(AgentLocation.isDue(lastLocated: at, now: at.addingTimeInterval(60 * 60)))
    }

    func testPlaceNameIsTownAndRegionElseCountry() {
        XCTAssertEqual(AgentLocation.placeName(locality: "Montpelier", region: "VT", country: "United States"),
                       "Montpelier, VT")
        XCTAssertEqual(AgentLocation.placeName(locality: "Singapore", region: "Singapore", country: "Singapore"),
                       "Singapore")
        XCTAssertEqual(AgentLocation.placeName(locality: " ", region: nil, country: "Iceland"), "Iceland")
        XCTAssertNil(AgentLocation.placeName(locality: nil, region: "", country: nil))
    }

    func testSnapshotLeavesTheFieldOutWhenNotShared() throws {
        var snapshot = try DeviceEvents.decode(SpecExampleTests.exampleContent())
        snapshot.agentLocation = nil
        let json = try DeviceEvents.encode(snapshot)
        XCTAssertFalse(json.contains("agent_location"), json)
        XCTAssertNil(try DeviceEvents.decode(json).agentLocation)
    }

    func testUnknownPlaceEncodesAsNull() throws {
        var snapshot = try DeviceEvents.decode(SpecExampleTests.exampleContent())
        snapshot.agentLocation = AgentLocation(lat: 44.3, lon: -72.6, precision: .city, place: nil, at: at)
        let json = try DeviceEvents.encode(snapshot)
        XCTAssertTrue(json.contains(#""place":null"#), json)
        XCTAssertEqual(try DeviceEvents.decode(json).agentLocation, snapshot.agentLocation)
    }
}
