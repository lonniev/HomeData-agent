import Foundation

/// The constants SPEC.md fixes. Change one here only when the spec changes.
public enum HomeDataSpec {
    /// Spec major version, sent as the rumor's `v` tag and the content's `v`.
    public static let version = 2

    public static let snapshotKind: UInt16 = 4360
    public static let wakeKind: UInt16 = 4361
    public static let sealKind: UInt16 = 13
    public static let giftWrapKind: UInt16 = 1059
    public static let relayListKind: UInt16 = 10002

    /// A snapshot's wraps expire this long after `taken_at` (NIP-40).
    public static let snapshotLifetime: TimeInterval = 5 * 24 * 60 * 60
    /// A wake counts only while younger than this, and its wrap expires after it.
    public static let wakeLifetime: TimeInterval = 60
    /// How long a snapshot waits on its HomeKit reads (SPEC.md, "Reads").
    public static let readDeadline: Duration = .seconds(10)
    /// How old a value may be when nothing keeps it current: one that arrived
    /// longer ago, with HomeKit not notifying its changes, is left out
    /// (SPEC.md, "Reads").
    public static let readingFreshness: TimeInterval = 15 * 60
    /// A device is reported at least this often, changed or not (SPEC.md,
    /// "What is reported").
    public static let reannounceAfter: TimeInterval = 12 * 60 * 60
    /// The app's publish interval until the owner changes it.
    public static let defaultPublishInterval: TimeInterval = 5 * 60

    /// The `expiration` a snapshot's wraps carry: `taken_at` + 5 days.
    public static func snapshotExpiry(takenAt: Date) -> Date {
        takenAt.addingTimeInterval(snapshotLifetime)
    }

    /// A device event's tags: `v`, then one `wake` per wake it answers.
    public static func snapshotTags(answering wakeIDs: [String]) -> [[String]] {
        [["v", String(version)]] + wakeIDs.map { ["wake", $0] }
    }
}
