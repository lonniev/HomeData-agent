import Foundation
import HomeDataCore
import NostrSDK

/// SPEC.md's events, built and opened with rust-nostr's NIP-44 and NIP-59.
/// Nothing here hand-rolls cryptography.
public enum HomeDataEvents {
    /// One gift wrap per part per reader. Each rumor is a kind 4360 dated
    /// `taken_at`; each wrap expires 5 days after `taken_at`.
    public static func snapshotWraps(_ snapshot: Snapshot, answering wakeIDs: [String],
                                     readers: [PublicKey], agent: Keys) throws -> [Event] {
        let takenAt = timestamp(snapshot.takenAt)
        let expiration = Tag.expiration(timestamp: timestamp(HomeDataSpec.snapshotExpiry(takenAt: snapshot.takenAt)))
        return try SnapshotParts.split(snapshot, answering: wakeIDs).flatMap { part in
            let rumor = EventBuilder(kind: Kind(kind: HomeDataSpec.snapshotKind), content: part.content)
                .tags(tags: try part.tags.map { try Tag.parse(data: $0) })
                .customCreatedAt(createdAt: takenAt)
                .finalizeUnsigned(publicKey: agent.publicKey())
            return try readers.map { reader in
                try nip59MakeGiftWrap(signer: agent, receiverPubkey: reader, rumor: rumor, extraTags: [expiration])
            }
        }
    }

    /// The wake inside a gift wrap addressed to the agent, or `nil` when it does
    /// not open. rust-nostr verifies the wrap and the seal and that the seal's
    /// pubkey is the rumor's (SPEC.md, wake rule 1); `Wake.isAccepted` does the rest.
    public static func wake(in giftWrap: Event, agent: Keys) -> Wake? {
        guard let gift = try? UnwrappedGift.fromGiftWrap(signer: agent, giftWrap: giftWrap),
              let id = gift.rumor().id() else { return nil }
        let rumor = gift.rumor()
        return Wake(id: id.toHex(), sender: gift.sender().toHex(), kind: rumor.kind().asU16(),
                    createdAt: Date(timeIntervalSince1970: TimeInterval(rumor.createdAt().asSecs())))
    }

    /// The agent's NIP-65 relay list (kind 10002), so readers find its relays
    /// from its npub alone.
    public static func relayList(_ relays: [String], agent: Keys) throws -> Event {
        try EventBuilder(kind: Kind(kind: HomeDataSpec.relayListKind), content: "")
            .tags(tags: try relays.map { try Tag.parse(data: ["r", $0]) })
            .finalize(signer: agent)
    }

    static func timestamp(_ date: Date) -> Timestamp {
        Timestamp.fromSecs(secs: UInt64(date.timeIntervalSince1970))
    }
}
