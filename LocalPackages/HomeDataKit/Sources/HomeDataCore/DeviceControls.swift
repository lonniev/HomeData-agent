import Foundation

/// Which of an accessory's characteristics can drive the app's local On/Off
/// toggle and Identify button. These controls are for the homeowner to confirm
/// which physical device is which; they are not part of SPEC.md.
public enum DeviceControls {
    /// One characteristic, described without HomeKit so the choice can be tested.
    public struct Candidate: Equatable, Sendable {
        /// `HMCharacteristic.characteristicType`.
        public var type: String
        public var writable: Bool

        public init(type: String, writable: Bool) {
            self.type = type
            self.writable = writable
        }
    }

    /// HAP "On" (Power State), used by lights, outlets and switches.
    public static let powerState = "00000025-0000-1000-8000-0026BB765291"
    /// HAP "Active", used by fans and some other actuators.
    public static let active = "000000B0-0000-1000-8000-0026BB765291"
    /// HAP "Identify", write-only.
    public static let identify = "00000014-0000-1000-8000-0026BB765291"

    /// The index of the characteristic the On/Off toggle writes: the first
    /// writable Power State, or else the first writable Active. `nil` when the
    /// accessory has neither, so no toggle is shown.
    public static func powerToggle(among candidates: [Candidate]) -> Int? {
        for type in [powerState, active] {
            if let index = candidates.firstIndex(where: { $0.type == type && $0.writable }) {
                return index
            }
        }
        return nil
    }

    /// The index of a writable Identify characteristic, if the accessory has one.
    public static func identifyCharacteristic(among candidates: [Candidate]) -> Int? {
        candidates.firstIndex { $0.type == identify && $0.writable }
    }
}

/// Runs one piece of work that may never answer, such as a HomeKit write to a
/// flaky accessory, and gives up at a deadline without waiting for it.
public enum Deadline {
    public struct TimedOut: Error, Equatable {
        public init() {}
    }

    /// The work's result, or throws `TimedOut` once `deadline` passes. Work
    /// still running at the deadline is cancelled and nothing waits for it.
    public static func run<Value: Sendable>(
        _ deadline: Duration,
        _ work: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let (events, sink) = AsyncStream.makeStream(of: Result<Value, Error>.self)
        let job = Task {
            do { sink.yield(.success(try await work())) } catch { sink.yield(.failure(error)) }
        }
        let timer = Task {
            try? await Task.sleep(for: deadline)
            sink.yield(.failure(TimedOut()))
        }
        defer {
            job.cancel()
            timer.cancel()
            sink.finish()
        }
        for await event in events {
            return try event.get()
        }
        throw CancellationError()
    }
}
