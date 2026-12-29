import XCTest
@testable import HomeDataCore

final class DeviceControlsTests: XCTestCase {
    typealias Candidate = DeviceControls.Candidate
    let brightness = "00000008-0000-1000-8000-0026BB765291"

    func testPrefersWritablePowerStateOverActive() {
        let candidates = [Candidate(type: DeviceControls.active, writable: true),
                          Candidate(type: DeviceControls.powerState, writable: true)]
        XCTAssertEqual(DeviceControls.powerToggle(among: candidates), 1)
    }

    func testFallsBackToWritableActive() {
        let candidates = [Candidate(type: DeviceControls.powerState, writable: false),
                          Candidate(type: brightness, writable: true),
                          Candidate(type: DeviceControls.active, writable: true)]
        XCTAssertEqual(DeviceControls.powerToggle(among: candidates), 2)
    }

    func testNoToggleWithoutAWritablePowerCharacteristic() {
        let candidates = [Candidate(type: DeviceControls.powerState, writable: false),
                          Candidate(type: DeviceControls.active, writable: false),
                          Candidate(type: brightness, writable: true)]
        XCTAssertNil(DeviceControls.powerToggle(among: candidates))
        XCTAssertNil(DeviceControls.powerToggle(among: []))
    }

    func testIdentifyNeedsAWritableIdentifyCharacteristic() {
        XCTAssertEqual(DeviceControls.identifyCharacteristic(among: [
            Candidate(type: DeviceControls.powerState, writable: true),
            Candidate(type: DeviceControls.identify, writable: true),
        ]), 1)
        XCTAssertNil(DeviceControls.identifyCharacteristic(among: [
            Candidate(type: DeviceControls.identify, writable: false),
        ]))
    }

    func testDeadlineReturnsWorkThatAnswersInTime() async throws {
        let value = try await Deadline.run(.seconds(10)) { 42 }
        XCTAssertEqual(value, 42)
    }

    func testDeadlinePassesOnTheWorksError() async {
        struct Failed: Error {}
        do {
            _ = try await Deadline.run(.seconds(10)) { throw Failed() }
            XCTFail("expected the error")
        } catch {
            XCTAssertTrue(error is Failed)
        }
    }

    func testDeadlineGivesUpOnWorkThatNeverAnswers() async {
        let start = ContinuousClock.now
        do {
            _ = try await Deadline.run(.milliseconds(200)) { () async throws -> Int in
                // Like a flaky accessory: ignores cancellation and answers much later.
                await Task { try? await Task.sleep(for: .seconds(30)) }.value
                return 1
            }
            XCTFail("expected a timeout")
        } catch {
            XCTAssertTrue(error is Deadline.TimedOut)
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }
}
