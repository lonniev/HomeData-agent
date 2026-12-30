import Foundation

/// When HomeKit last handed the agent each characteristic's value, and which
/// of those values a snapshot may publish (SPEC.md, "Reads").
///
/// A value arrives when a read answers, on time or late, or when HomeKit
/// notifies a change. HomeKit refuses reads from an app in the background,
/// and a sleepy sensor often misses the read deadline, so the deadline's
/// answers alone left whole snapshots without a single reading. Notifications
/// keep arriving in the background once enabled, and while one is on, the
/// value HomeKit last sent is still the characteristic's value.
public struct Observations<ID: Hashable & Sendable>: Sendable {
    private var arrivals: [ID: Date] = [:]

    public init() {}

    /// A value arrived from HomeKit at `time`. An older arrival never replaces a newer one.
    public mutating func record(_ id: ID, at time: Date) {
        arrivals[id] = max(time, arrivals[id] ?? time)
    }

    /// When `id`'s value arrived, if a snapshot taken at `now` may publish it:
    /// it arrived within `freshness`, or HomeKit notifies its changes. `nil`
    /// when it never arrived, or arrived too long ago with nothing keeping it current.
    public func observedAt(_ id: ID, now: Date, notifying: Bool,
                           freshness: TimeInterval = HomeDataSpec.readingFreshness) -> Date? {
        guard let arrived = arrivals[id] else { return nil }
        return notifying || now.timeIntervalSince(arrived) <= freshness ? arrived : nil
    }
}

/// How a snapshot's HomeKit reads went, for the app's dashboard: the one place
/// a homeowner can see why readings are missing.
public struct ReadTally: Equatable, Sendable {
    /// Readable characteristics asked.
    public var asked: Int
    /// Reads that answered by the deadline.
    public var answered: Int
    /// Reads HomeKit refused, counted by `HMError` code.
    public var refused: [Int: Int]
    /// Values the snapshot published, from reads and notifications together.
    public var published: Int

    public init(asked: Int, answered: Int, refused: [Int: Int], published: Int) {
        self.asked = asked
        self.answered = answered
        self.refused = refused
        self.published = published
    }

    /// Reads still out at the deadline; a late answer still counts for the next snapshot.
    public var waiting: Int { max(0, asked - answered - refused.values.reduce(0, +)) }

    /// `HMError.Code.missingEntitlement`, which HomeKit returns to a read from
    /// an app in the background ("Handler does not support background access").
    public static let backgroundRefusal = 80

    /// Whether HomeKit refused reads because the app was in the background.
    public var refusedInBackground: Bool { refused[Self.backgroundRefusal, default: 0] > 0 }

    /// One line for the dashboard, such as
    /// "12 of 214 reads answered · 190 refused (HomeKit error 80) · 12 late · 31 values published".
    public var summary: String {
        var parts = ["\(answered) of \(asked) reads answered"]
        for (code, count) in refused.sorted(by: { $0.key < $1.key }) {
            parts.append("\(count) refused (HomeKit error \(code))")
        }
        if waiting > 0 { parts.append("\(waiting) late") }
        parts.append(published == 1 ? "1 value published" : "\(published) values published")
        return parts.joined(separator: " · ")
    }
}
