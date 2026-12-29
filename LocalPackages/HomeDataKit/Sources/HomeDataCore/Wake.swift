import Foundation

/// A wake rumor after it has been unwrapped and its seal verified.
public struct Wake: Equatable, Sendable {
    /// The rumor's id, which the answering snapshot names in a `wake` tag.
    public let id: String
    /// The seal's hex pubkey, which NIP-59 unwrapping has checked equals the rumor's.
    public let sender: String
    public let kind: UInt16
    public let createdAt: Date

    public init(id: String, sender: String, kind: UInt16, createdAt: Date) {
        self.id = id
        self.sender = sender
        self.kind = kind
        self.createdAt = createdAt
    }

    /// SPEC.md's acceptance rules 2 and 3 (rule 1, the seal, is the unwrapper's):
    /// the sender is on the allowlist, and the rumor is a 4361 less than 60
    /// seconds old. Anything else is dropped without a reply.
    public func isAccepted(allowlist: Set<String>, now: Date) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return kind == HomeDataSpec.wakeKind
            && allowlist.contains(sender)
            && age >= 0 && age < HomeDataSpec.wakeLifetime
    }
}
