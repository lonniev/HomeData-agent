import Foundation
import XCTest
@testable import HomeDataCore

final class DeviceEventsTests: XCTestCase {
    let takenAt = Date(timeIntervalSince1970: 1_798_500_000)

    func snapshot(devices count: Int, readingsEach: Int) -> Snapshot {
        let devices = (0..<count).map { n in
            Device(
                deviceID: DeviceID.forAccessory(UUID()),
                accessory: "Sensor \(n)", room: "Room \(n % 7)", manufacturer: "Eve Systems", model: nil,
                category: "00000004-0000-1000-8000-0026BB765291", reachable: true,
                battery: Battery(level: 50, low: false, charging: nil),
                readings: (0..<readingsEach).map { r in
                    Reading(service: "Service \(r)", serviceType: "0000008A-0000-1000-8000-0026BB765291",
                            characteristicType: "00000011-0000-1000-8000-0026BB765291", name: "Current Temperature",
                            value: .number(Double(r) + 0.5), format: "float", unit: "°C", observedAt: takenAt)
                })
        }
        return Snapshot(takenAt: takenAt, home: HomeRef(id: "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", name: "Farmhouse"), owners: [String(repeating: "ab", count: 32)],
                        agent: AgentInfo(version: "0.1.0", platform: "iPadOS"), devices: devices)
    }

    func testEachDeviceIsItsOwnEventWithTheSpecTags() throws {
        let whole = snapshot(devices: 3, readingsEach: 2)
        let events = try DeviceEvents.events(for: whole, answering: ["9b2e", "77aa"])
        XCTAssertEqual(events.count, 3)
        for (event, device) in zip(events, whole.devices) {
            XCTAssertEqual(event.tags, [["v", "2"], ["wake", "9b2e"], ["wake", "77aa"]])
            let content = try DeviceEvents.decode(event.content)
            XCTAssertEqual(content.v, 2)
            XCTAssertEqual(content.device, device)
            XCTAssertEqual(content.takenAt, whole.takenAt)
            XCTAssertEqual(content.home, whole.home)
            XCTAssertEqual(content.owners, whole.owners, "every device event names the owners")
            XCTAssertFalse(event.content.contains("\"devices\""), "one device, not a list")
        }
    }

    func testALargeHomeStillSendsOneSmallEventPerDevice() throws {
        let whole = snapshot(devices: 120, readingsEach: 12)
        let events = try DeviceEvents.events(for: whole, answering: [])
        XCTAssertEqual(try events.map { try DeviceEvents.decode($0.content).device }, whole.devices)
        for event in events {
            let rumor = try DeviceEvents.rumorBytes(content: event.content, tags: event.tags)
            XCTAssertLessThanOrEqual(NIP44.sealBytes(rumorBytes: rumor), NIP44.maxPlaintextBytes)
            XCTAssertLessThan(event.content.utf8.count, 20_000, "one device stays far below the wrap limit")
        }
    }

    func testAHomeWithNoIncludedDevicesPublishesNoReport() throws {
        let events = try DeviceEvents.events(for: snapshot(devices: 0, readingsEach: 0), answering: [])
        XCTAssertEqual(events, [])
    }

    func testAReportCarriesNoSnapshotID() throws {
        let events = try DeviceEvents.events(for: snapshot(devices: 2, readingsEach: 1), answering: [])
        XCTAssertEqual(events.count, 2)
        for event in events {
            XCTAssertFalse(event.content.contains("snapshot_id"), event.content)
        }
    }

    func testADeviceTooLargeForAnyWrapIsRefusedByName() {
        let huge = snapshot(devices: 1, readingsEach: 400)
        XCTAssertThrowsError(try DeviceEvents.events(for: huge, answering: [])) { error in
            XCTAssertEqual(error as? DeviceEventsError, .deviceTooLarge(deviceID: huge.devices[0].deviceID))
        }
    }

    /// The `calc_padded_len` vectors from NIP-44's test vectors.
    func testPaddingMatchesNIP44() {
        let vectors = [(16, 32), (32, 32), (33, 64), (37, 64), (45, 64), (49, 64), (64, 64), (65, 96),
                       (100, 128), (111, 128), (200, 224), (250, 256), (320, 320), (383, 384), (384, 384),
                       (400, 448), (500, 512), (512, 512), (515, 640), (700, 768), (800, 896), (900, 1024),
                       (1020, 1024), (65536, 65536)]
        for (unpadded, padded) in vectors {
            XCTAssertEqual(NIP44.paddedLength(unpadded), padded, "padded length of \(unpadded)")
        }
    }
}
