import Foundation
import XCTest
@testable import HomeDataCore

/// SPEC.md is the contract, so these tests read its worked example straight
/// from the file rather than from a copy that could drift.
final class SpecExampleTests: XCTestCase {
    static let specURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SPEC.md")

    /// The example snapshot content: the ```json block that has a `snapshot_id`.
    static func exampleContent() throws -> String {
        let spec = try String(contentsOf: specURL, encoding: .utf8)
        let blocks = spec.components(separatedBy: "```json\n").dropFirst()
            .compactMap { $0.components(separatedBy: "\n```").first }
        return try XCTUnwrap(blocks.first { $0.contains("\"snapshot_id\"") })
    }

    func testExampleDeviceIDsDeriveFromTheirHomeKitIdentifiers() throws {
        let snapshot = try SnapshotJSON.decode(Self.exampleContent())
        let identifiers = ["3f2a6c1e-8b4d-4e7a-9c55-1d2e0f6a7b81", "a1c4e9d2-5f37-4b18-8e6a-2c9b7d0f4e13"]
        let derived = try identifiers.map { DeviceID.forAccessory(try XCTUnwrap(UUID(uuidString: $0))) }
        XCTAssertEqual(derived, snapshot.devices.map(\.deviceID))
        XCTAssertEqual(derived, ["850dcdf3-cee8-5ca6-bc33-8c85c0e720dc", "147663f1-9fd0-540c-8600-db34fc9710be"])
    }

    func testUUID5MatchesTheRFC4122Construction() {
        // Python: uuid.uuid5(uuid.NAMESPACE_DNS, "python.org")
        let dns = UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!
        XCTAssertEqual(DeviceID.uuid5(namespace: dns, name: "python.org"), "886313e1-3b8a-5372-9b90-0c9aee199e5d")
    }

    func testExampleDecodesToTheSpecifiedValues() throws {
        let snapshot = try SnapshotJSON.decode(Self.exampleContent())
        XCTAssertEqual(snapshot.v, 1)
        XCTAssertEqual(snapshot.snapshotID, "d2ef82e2-345a-4b30-936b-4d558a6e4659")
        XCTAssertEqual(snapshot.takenAt, Date(timeIntervalSince1970: 1_798_500_000))
        XCTAssertEqual(snapshot.home, HomeRef(id: "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", name: "Farmhouse"))
        XCTAssertEqual(snapshot.owners, ["694a5d44e800667c50b55e6df32cccebf8c336683bc112608067db26feb4f63c"])
        XCTAssertEqual(snapshot.readers, ["b3c1d8a0e4f2765c9a1b0e3d5f7c2a4b6d8e0f1a3c5b7d9e2f4a6c8b0d1e3f5a"])
        XCTAssertEqual(snapshot.agent, AgentInfo(version: "0.1.0", platform: "macCatalyst"))
        XCTAssertEqual(snapshot.agentLocation, AgentLocation(lat: 44.3, lon: -72.6, precision: .city,
                                                             place: "Montpelier, VT",
                                                             at: Date(timeIntervalSince1970: 1_798_496_467)))
        let barn = snapshot.devices[1]
        XCTAssertFalse(barn.reachable)
        XCTAssertEqual(barn.battery, Battery(level: 9, low: true, charging: nil))
        XCTAssertEqual(barn.readings.first?.value, .number(1))
        XCTAssertNil(barn.readings.first?.unit)
        XCTAssertEqual(snapshot.devices[0].readings.map(\.value), [.number(18.4), .number(41)])
    }

    /// Re-encoding the example gives the same JSON: the same keys at every
    /// level, nulls kept as nulls, and the same values.
    func testEncodingReproducesTheExampleJSON() throws {
        let example = try Self.exampleContent()
        let encoded = try SnapshotJSON.encode(SnapshotJSON.decode(example))
        XCTAssertEqual(try JSONTree(json: encoded), try JSONTree(json: example))
        XCTAssertTrue(encoded.contains("\"taken_at\":\"2026-12-28T23:20:00Z\""))
        XCTAssertTrue(encoded.contains("\"charging\":null"))
        XCTAssertTrue(encoded.contains("\"unit\":null"))
    }
}

/// A JSON value compared by kind as well as value, so `1`, `true` and `"1"`
/// differ, and so do a null and a missing key.
indirect enum JSONTree: Equatable {
    case object([String: JSONTree]), array([JSONTree]), string(String), number(Double), bool(Bool), null

    init(json: String) throws {
        self = try JSONDecoder().decode(JSONTree.self, from: Data(json.utf8))
    }
}

extension JSONTree: Decodable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONTree].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONTree].self)) }
    }
}
