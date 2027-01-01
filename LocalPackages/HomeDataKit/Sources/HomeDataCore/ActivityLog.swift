import Foundation

/// Something the app's activity logs keep, with the words its row shows.
public protocol ActivityEvent: Equatable, Sendable {
    /// Whether this event only repeats `earlier`, so that both share one row.
    func repeats(_ earlier: Self) -> Bool
    /// The row's text when the event happened once.
    var title: String { get }
    /// The row's text when it repeated, before "12 times since 12:50 AM".
    var repeatedTitle: String { get }
    /// The smaller second line, if there is more to say.
    var detail: String? { get }
}

/// A short log for the app's own screens, newest first. It lives in memory
/// only and is never published. Repeats in a row fold into one entry.
public struct ActivityLog<Event: ActivityEvent>: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let id: Int
        /// The latest of the events folded here.
        public fileprivate(set) var event: Event
        public let first: Date
        public fileprivate(set) var last: Date
        public fileprivate(set) var count: Int
    }

    public private(set) var entries: [Entry] = []
    private var nextID = 0
    private let limit: Int

    public init(limit: Int = 100) {
        self.limit = limit
    }

    public mutating func record(_ event: Event, at time: Date) {
        if let latest = entries.first, event.repeats(latest.event) {
            entries[0].event = event
            entries[0].last = time
            entries[0].count += 1
            return
        }
        entries.insert(Entry(id: nextID, event: event, first: time, last: time, count: 1), at: 0)
        nextID += 1
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }
}

/// What one relay said about the Device Reports of one publish cycle.
public struct RelayBatch: ActivityEvent {
    public private(set) var accepted = 0
    /// How many reports the relay did not take, by the reason given.
    public private(set) var refused: [String: Int] = [:]

    public init() {}

    public mutating func add(refusal: String?) {
        if let refusal { refused[refusal, default: 0] += 1 } else { accepted += 1 }
    }

    public var sent: Int { accepted + refused.values.reduce(0, +) }

    /// "0 of 30 accepted"
    public var title: String { "\(accepted) of \(sent) accepted" }

    public var repeatedTitle: String {
        if refused.isEmpty { return "Accepted" }
        return accepted == 0 ? "Refused" : title
    }

    /// The reasons, most common first, each with its count when there are several.
    public var detail: String? {
        guard !refused.isEmpty else { return nil }
        return refused.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { refused.count == 1 ? $0.key : "\($0.value) × \($0.key)" }
            .joined(separator: "\n")
    }

    /// Batches taken whole repeat each other whatever their size, and so do
    /// batches refused whole for the same reasons. Partial ones must be equal.
    public func repeats(_ earlier: RelayBatch) -> Bool {
        if refused.isEmpty && earlier.refused.isEmpty { return true }
        if accepted == 0 && earlier.accepted == 0 { return reasonKinds == earlier.reasonKinds }
        return self == earlier
    }

    /// The reasons with their numbers blanked: "retry in 12 s" and
    /// "retry in 9 s" are one reason.
    private var reasonKinds: Set<String> {
        Set(refused.keys.map { $0.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression) })
    }
}

/// How many of an accessory's reads in one snapshot did not answer in time or
/// were refused.
public struct ReadProblem: Equatable, Sendable {
    public var asked: Int
    /// Reads still out at the read deadline.
    public var late: Int
    /// Reads HomeKit refused, counted by `HMError` code.
    public var refused: [Int: Int]

    /// `nil` when every read answered.
    public init?(asked: Int, late: Int, refused: [Int: Int]) {
        guard late > 0 || !refused.isEmpty else { return nil }
        self.asked = asked
        self.late = late
        self.refused = refused
    }
}

/// Something that happened to one device, for its sheet's Activity section.
public enum DeviceActivity: ActivityEvent {
    /// A change made in the app that the device took after `accepted` seconds.
    /// `reported` is the state read back, known after `total` seconds.
    case switched(on: Bool, reported: Bool?, accepted: TimeInterval, total: TimeInterval)
    case switchFailed(on: Bool, reason: String, after: TimeInterval)
    case identified
    case identifyFailed(reason: String)
    case readProblem(ReadProblem)

    public func repeats(_ earlier: DeviceActivity) -> Bool {
        switch (self, earlier) {
        case (.readProblem(let now), .readProblem(let before)):
            (now.late > 0) == (before.late > 0) && Set(now.refused.keys) == Set(before.refused.keys)
        case (.identified, .identified): true
        case (.identifyFailed(let now), .identifyFailed(let before)): now == before
        default: false
        }
    }

    public var title: String {
        switch self {
        case .switched(let on, let reported, _, let total):
            switch reported {
            case nil: "\(Self.word(on)), not confirmed"
            case on: "\(Self.word(on)), confirmed in \(Self.seconds(total))"
            default: "\(Self.word(on)), but it still reports \(Self.word(!on))"
            }
        case .switchFailed(let on, _, let after): "\(Self.word(on)) failed after \(Self.seconds(after))"
        case .identified: "Identify sent"
        case .identifyFailed: "Identify failed"
        case .readProblem(let problem): problem.late > 0 ? "Read timed out" : "Read refused"
        }
    }

    public var repeatedTitle: String { title }

    public var detail: String? {
        switch self {
        case .switched(_, let reported, let accepted, _):
            return "Device accepted it in \(Self.seconds(accepted))" + (reported == nil ? ", then could not be read" : "")
        case .switchFailed(_, let reason, _), .identifyFailed(let reason):
            return reason
        case .identified:
            return nil
        case .readProblem(let problem):
            var parts = problem.late > 0 ? ["\(problem.late) of \(problem.asked) reads late"] : []
            for (code, count) in problem.refused.sorted(by: { $0.key < $1.key }) {
                let why = code == ReadTally.backgroundRefusal ? "app in background" : "HomeKit error \(code)"
                parts.append("\(count) of \(problem.asked) refused (\(why))")
            }
            return parts.joined(separator: " · ")
        }
    }

    private static func word(_ on: Bool) -> String { on ? "On" : "Off" }

    private static func seconds(_ time: TimeInterval) -> String {
        String(format: "%.1f s", time)
    }
}
