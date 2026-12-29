import Foundation
import XCTest
@testable import HomeDataCore

final class DeviceSelectionTests: XCTestCase {
    func placed(_ id: String, room: String?) -> PlacedDevice {
        PlacedDevice(device: Device(deviceID: id, accessory: id, room: room ?? "", manufacturer: nil, model: nil,
                                    category: "sensor", reachable: true, battery: nil, readings: []),
                     roomID: room)
    }

    var home: [PlacedDevice] {
        [placed("kitchen-1", room: "kitchen"), placed("kitchen-2", room: "kitchen"),
         placed("barn-1", room: "barn"), placed("loose", room: nil)]
    }

    func ids(_ devices: [Device]) -> [String] { devices.map(\.deviceID) }

    func testEverythingIsIncludedByDefault() {
        XCTAssertEqual(ids(DeviceSelection().included(home)), ["kitchen-1", "kitchen-2", "barn-1", "loose"])
    }

    func testAnExcludedRoomLeavesOutAllItsDevices() {
        var selection = DeviceSelection()
        selection.setRoom("kitchen", included: false)
        XCTAssertEqual(ids(selection.included(home)), ["barn-1", "loose"])
        selection.setRoom("kitchen", included: true)
        XCTAssertEqual(ids(selection.included(home)), ["kitchen-1", "kitchen-2", "barn-1", "loose"])
    }

    func testAnExcludedDeviceIsLeftOutOnItsOwn() {
        var selection = DeviceSelection()
        selection.setDevice("kitchen-1", included: false)
        XCTAssertEqual(ids(selection.included(home)), ["kitchen-2", "barn-1", "loose"])
    }

    func testADeviceExcludedOnItsOwnStaysOutWhenItsRoomIsIncludedAgain() {
        var selection = DeviceSelection()
        selection.setDevice("kitchen-1", included: false)
        selection.setRoom("kitchen", included: false)
        selection.setRoom("kitchen", included: true)
        XCTAssertEqual(ids(selection.included(home)), ["kitchen-2", "barn-1", "loose"])
    }

    func testANewDeviceIsIncluded() {
        let selection = DeviceSelection(excludedDevices: ["barn-1"], excludedRooms: ["kitchen"])
        XCTAssertEqual(ids(selection.included(home + [placed("new", room: "barn"), placed("new-kitchen", room: "kitchen")])),
                       ["loose", "new"])
    }
}
