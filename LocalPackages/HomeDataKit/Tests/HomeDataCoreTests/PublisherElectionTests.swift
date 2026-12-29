import HomeDataCore
import XCTest

final class PublisherElectionTests: XCTestCase {
    private let home = "home-a"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func device(_ id: String, _ kind: AgentDeviceKind, homes: [String]? = nil,
                        seen ago: TimeInterval = 0) -> AgentDevice {
        AgentDevice(id: id, name: id, kind: kind, homeIDs: homes ?? [home], lastSeen: now.addingTimeInterval(-ago))
    }

    func testAPublishingMacStaysAwakeUnlessThePatronTurnedItOff() {
        XCTAssertEqual(MacWakefulness.of(publishing: true, keepAwake: true), .systemAwake)
        XCTAssertEqual(MacWakefulness.of(publishing: true, keepAwake: false), .appAwake)
    }

    func testAMacStandingByHoldsNothing() {
        XCTAssertEqual(MacWakefulness.of(publishing: false, keepAwake: true), .off)
        XCTAssertEqual(MacWakefulness.of(publishing: false, keepAwake: false), .off)
    }

    func testAutoPicksTheMacOverAnIPadWithASmallerID() {
        let devices = [device("a-ipad", .iPad), device("z-mac", .mac)]
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: nil), "z-mac")
    }

    func testAutoPicksTheSmallestIDWhenThereIsNoMac() {
        let devices = [device("c", .iPhone), device("b", .iPad)]
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: nil), "b")
    }

    func testAutoPicksTheSmallestIDAmongSeveralMacs() {
        let devices = [device("m2", .mac), device("a", .iPad), device("m1", .mac)]
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: nil), "m1")
    }

    func testAutoPickIsTheSameWhateverOrderEachDeviceListsThem() {
        let devices = [device("ipad", .iPad), device("mac", .mac), device("phone", .iPhone)]
        let elected = Set([devices, devices.reversed(), [devices[1], devices[2], devices[0]]].map {
            PublisherElection.publisher(ofHome: home, devices: $0, choice: nil)
        })
        XCTAssertEqual(elected, ["mac"])
    }

    func testAutoPickIgnoresDevicesThatDoNotSeeTheHome() {
        let devices = [device("mac", .mac, homes: ["home-b"]), device("ipad", .iPad)]
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: nil), "ipad")
        XCTAssertNil(PublisherElection.publisher(ofHome: "home-c", devices: devices, choice: nil))
    }

    func testAStaleMacStaysElectedUntilSomeoneTakesOver() {
        let devices = [device("ipad", .iPad), device("mac", .mac, seen: 86_400)]
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: nil), "mac")
    }

    func testAChoiceBeatsTheAutoPick() {
        let devices = [device("ipad", .iPad), device("mac", .mac)]
        let choice = PublisherChoice(deviceID: "ipad", chosenAt: now)
        XCTAssertEqual(PublisherElection.publisher(ofHome: home, devices: devices, choice: choice), "ipad")
    }

    func testSimultaneousChoicesSettleTheSameOnBothDevices() {
        let mac = PublisherChoice(deviceID: "mac", chosenAt: now)
        let ipad = PublisherChoice(deviceID: "ipad", chosenAt: now)
        XCTAssertEqual(PublisherChoice.settle(mac, ipad), ipad)
        XCTAssertEqual(PublisherChoice.settle(ipad, mac), ipad)
    }

    func testTheLaterChoiceWins() {
        let earlier = PublisherChoice(deviceID: "a", chosenAt: now)
        let later = PublisherChoice(deviceID: "b", chosenAt: now.addingTimeInterval(1))
        XCTAssertEqual(PublisherChoice.settle(earlier, later), later)
        XCTAssertEqual(PublisherChoice.settle(later, earlier), later)
        XCTAssertEqual(PublisherChoice.settle(nil, earlier), earlier)
        XCTAssertNil(PublisherChoice.settle(nil, nil))
    }

    func testStaleAfterIsThreeIntervalsWithAFloor() {
        XCTAssertEqual(PublisherElection.staleAfter(publishInterval: 600), 1800)
        XCTAssertEqual(PublisherElection.staleAfter(publishInterval: 60), 900)
    }

    func testTakeOverIsOfferedOnlyForAStalePublisher() {
        let fresh = [device("mac", .mac, seen: 899), device("ipad", .iPad)]
        let stale = [device("mac", .mac, seen: 901), device("ipad", .iPad)]
        func offered(_ devices: [AgentDevice], by id: String = "ipad") -> Bool {
            PublisherElection.canTakeOver(from: "mac", by: id, devices: devices, now: now, publishInterval: 60)
        }
        XCTAssertFalse(offered(fresh))
        XCTAssertTrue(offered(stale))
        XCTAssertFalse(offered(stale, by: "mac"), "a device never takes over from itself")
    }

    func testTakeOverIsOfferedForAChosenDeviceThatNeverAnnounced() {
        XCTAssertTrue(PublisherElection.canTakeOver(from: "gone", by: "ipad", devices: [device("ipad", .iPad)],
                                                    now: now, publishInterval: 300))
        XCTAssertFalse(PublisherElection.canTakeOver(from: nil, by: "ipad", devices: [], now: now, publishInterval: 300))
    }

}
