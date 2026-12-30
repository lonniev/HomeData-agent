import Foundation
import XCTest
@testable import HomeDataCore

final class HomeLocationTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_798_496_467)

    private func stored(at: Date, device: String = "iPad", lat: Double = 44.26012, lon: Double = -72.57539) -> HomeLocation {
        HomeLocation(lat: lat, lon: lon, precision: .city, place: "Montpelier, VT", at: at, fromDevice: device)
    }

    func testKeyIsByHomeID() {
        XCTAssertEqual(HomeLocationSync.key(homeID: "abc"), "homeLocation.abc")
    }

    func testAutomaticCaptureOnlyWhenUnset() {
        XCTAssertTrue(HomeLocationSync.shouldCaptureAutomatically(stored: nil, precision: .city, canLocate: true))
        XCTAssertFalse(HomeLocationSync.shouldCaptureAutomatically(stored: stored(at: at), precision: .city, canLocate: true))
        XCTAssertFalse(HomeLocationSync.shouldCaptureAutomatically(stored: nil, precision: .off, canLocate: true))
        XCTAssertFalse(HomeLocationSync.shouldCaptureAutomatically(stored: nil, precision: .exact, canLocate: false))
    }

    func testMergeKeepsTheLaterCapture() {
        let older = stored(at: at, device: "iPhone")
        let newer = stored(at: at.addingTimeInterval(60), device: "iPad")
        XCTAssertEqual(HomeLocationSync.merge(older, newer), newer)
        XCTAssertEqual(HomeLocationSync.merge(newer, older), newer)
        XCTAssertEqual(HomeLocationSync.merge(nil, older), older)
        XCTAssertEqual(HomeLocationSync.merge(older, nil), older)
        XCTAssertNil(HomeLocationSync.merge(nil, nil))
    }

    func testCaptureStoresExactCoordinates() throws {
        let captured = try XCTUnwrap(HomeLocationSync.captured(lat: 44.260123456, lon: -72.575391234,
                                                               place: "Montpelier, VT", at: at,
                                                               fromDevice: "iPad", precision: .city))
        XCTAssertEqual(captured.lat, 44.26012, accuracy: 1e-9)
        XCTAssertEqual(captured.lon, -72.57539, accuracy: 1e-9)
        XCTAssertEqual(captured.fromDevice, "iPad")
        XCTAssertNil(HomeLocationSync.captured(lat: 44.26, lon: -72.57, place: nil, at: at,
                                               fromDevice: "iPad", precision: .off))
    }

    func testPayloadFollowsTheCurrentPrecision() throws {
        let home = try XCTUnwrap(HomeLocationSync.captured(lat: 44.260123456, lon: -72.575391234,
                                                           place: "Montpelier, VT", at: at,
                                                           fromDevice: "iPhone", precision: .exact))
        let city = try XCTUnwrap(HomeLocationSync.payload(home, precision: .city))
        XCTAssertEqual(city.lat, 44.3, accuracy: 1e-9)
        XCTAssertEqual(city.lon, -72.6, accuracy: 1e-9)
        XCTAssertEqual(city.precision, .city)
        let exact = try XCTUnwrap(HomeLocationSync.payload(home, precision: .exact))
        XCTAssertEqual(exact.lat, 44.26012, accuracy: 1e-9)
        XCTAssertNil(HomeLocationSync.payload(home, precision: .off))
        XCTAssertNil(HomeLocationSync.payload(nil, precision: .city))
    }

    func testStoredRecordUsesFromDevice() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(decoding: try encoder.encode(stored(at: at)), as: UTF8.self)
        XCTAssertTrue(json.contains("\"from_device\""), json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(HomeLocation.self, from: Data(json.utf8)), stored(at: at))
    }

    func testSnapshotCarriesHomeLocationAndTheOldName() throws {
        var snapshot = try SnapshotJSON.decode(SpecExampleTests.exampleContent())
        let payload = AgentLocation(lat: 44.3, lon: -72.6, precision: .city, place: "Montpelier, VT", at: at)
        snapshot.homeLocation = payload
        snapshot.agentLocation = payload
        let json = try SnapshotJSON.encode(snapshot)
        XCTAssertTrue(json.contains("\"home_location\""), json)
        XCTAssertTrue(json.contains("\"agent_location\""), json)
        let decoded = try SnapshotJSON.decode(json)
        XCTAssertEqual(decoded.homeLocation, payload)
        XCTAssertEqual(decoded.agentLocation, payload)

        snapshot.homeLocation = nil
        snapshot.agentLocation = nil
        let empty = try SnapshotJSON.encode(snapshot)
        XCTAssertFalse(empty.contains("home_location"), empty)
        XCTAssertFalse(empty.contains("agent_location"), empty)
    }
}
