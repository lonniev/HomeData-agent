import Foundation
import HomeDataCore
import NostrSDK

/// SPEC.md's events, built and opened with rust-nostr. The NIP-44 encryption,
/// the signatures and the one-time keys are all the library's; nothing here
/// hand-rolls cryptography.
public enum HomeDataEvents {
    /// Keys given as npubs or hex, as the hex pubkeys a snapshot's `owners`
    /// and `readers` carry. A key that does not parse is left out.
    public static func hexPubkeys(_ keys: [String]) -> [String] {
        keys.compactMap { try? PublicKey.parse(publicKey: $0).toHex() }
    }

    /// One gift wrap per device per reader. Each rumor is a kind 4360 dated
    /// `taken_at`; each wrap expires 5 days after `taken_at`.
    public static func snapshotWraps(_ snapshot: Snapshot, answering wakeIDs: [String],
                                     readers: [PublicKey], agent: Keys) throws -> [Event] {
        let takenAt = timestamp(snapshot.takenAt)
        let expiration = Tag.expiration(timestamp: timestamp(HomeDataSpec.snapshotExpiry(takenAt: snapshot.takenAt)))
        return try DeviceEvents.events(for: snapshot, answering: wakeIDs).flatMap { event in
            let rumor = EventBuilder(kind: Kind(kind: HomeDataSpec.snapshotKind), content: event.content)
                .tags(tags: try event.tags.map { try Tag.parse(data: $0) })
                .customCreatedAt(createdAt: takenAt)
                .finalizeUnsigned(publicKey: agent.publicKey())
            return try readers.map { try giftWrap(rumor, to: $0, from: agent, expiration: expiration) }
        }
    }

    /// Seals `rumor` from `author` and gift-wraps it to `recipient` (NIP-59),
    /// with the real time on both: SPEC.md does not backdate. rust-nostr's own
    /// `nip59MakeGiftWrap` always backdates, so the two layers are put together
    /// here from its NIP-44 encryption and its signing.
    public static func giftWrap(_ rumor: UnsignedEvent, to recipient: PublicKey, from author: Keys,
                                expiration: Tag) throws -> Event {
        let now = Timestamp.now()
        let seal = try EventBuilder(
            kind: Kind(kind: HomeDataSpec.sealKind),
            content: nip44Encrypt(secretKey: author.secretKey(), publicKey: recipient,
                                  content: rumor.ensureId().asJson(), version: .v2))
            .customCreatedAt(createdAt: now)
            .finalize(signer: author)
        let oneTime = Keys.generate()
        return try EventBuilder(
            kind: Kind(kind: HomeDataSpec.giftWrapKind),
            content: nip44Encrypt(secretKey: oneTime.secretKey(), publicKey: recipient,
                                  content: seal.asJson(), version: .v2))
            .tags(tags: [Tag.publicKey(publicKey: recipient), expiration])
            .customCreatedAt(createdAt: now)
            .finalize(signer: oneTime)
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

    /// The agent's public profile (kind 0, NIP-01): its name, a short about,
    /// and its NIP-05 identifier when one is set. Published at startup and when
    /// the identifier changes, never on a publish tick.
    public static func profile(nip05: String, agent: Keys) throws -> Event {
        let record = MetadataRecord(
            name: "HomeData agent",
            about: "Publishes this home's HomeKit sensor snapshots, encrypted to allowlisted readers.",
            nip05: nip05.isEmpty ? nil : nip05)
        return try Metadata.fromRecord(r: record).finalize(signer: agent)
    }

    static func timestamp(_ date: Date) -> Timestamp {
        Timestamp.fromSecs(secs: UInt64(date.timeIntervalSince1970))
    }
}
