import Foundation
import HomeDataCore
import NostrSDK
import XCTest
@testable import HomeDataNostr

/// Round trips through rust-nostr: what the agent wraps, a reader opens, and
/// the other way round for wakes. These run on macOS, where the SDK's binary is.
final class HomeDataEventsTests: XCTestCase {
    let agent = Keys.generate()
    let reader = Keys.generate()
    let snapshot = Snapshot(
        takenAt: Date(timeIntervalSince1970: 1_798_500_000), home: HomeRef(id: "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", name: "Farmhouse"),
        owners: [String(repeating: "ab", count: 32)],
        agent: AgentInfo(version: "0.1.0", platform: "macCatalyst"),
        devices: [Device(deviceID: DeviceID.forAccessory(UUID()), accessory: "Barn Door", room: "Barn",
                         manufacturer: "Aqara", model: nil, category: "0000000A-0000-1000-8000-0026BB765291",
                         reachable: true, battery: nil, readings: [])])

    func testEachReaderOpensItsOwnWrapOfTheSnapshot() throws {
        let second = Keys.generate()
        let wraps = try HomeDataEvents.snapshotWraps(snapshot, answering: ["9b2e"],
                                                     readers: [reader.publicKey(), second.publicKey()], agent: agent)
        XCTAssertEqual(wraps.count, 2)

        let wrap = wraps[0]
        XCTAssertEqual(wrap.kind().asU16(), HomeDataSpec.giftWrapKind)
        XCTAssertNotEqual(wrap.author(), agent.publicKey(), "a wrap is signed by a one-time key")
        XCTAssertTrue(wrap.verify())
        let now = Date().timeIntervalSince1970
        XCTAssertEqual(Double(wrap.createdAt().asSecs()), now, accuracy: 5, "the wrap is not backdated")
        let tags = wrap.tags().map { $0.toVec() }
        XCTAssertTrue(tags.contains(["p", reader.publicKey().toHex()]))
        XCTAssertTrue(tags.contains(["expiration", "1798932000"]))

        let seal = try Event.fromJson(json: nip44Decrypt(secretKey: reader.secretKey(), publicKey: wrap.author(),
                                                         payload: wrap.content()))
        XCTAssertEqual(seal.kind().asU16(), HomeDataSpec.sealKind)
        XCTAssertEqual(seal.author(), agent.publicKey())
        XCTAssertEqual(Double(seal.createdAt().asSecs()), now, accuracy: 5, "the seal is not backdated")

        let gift = try UnwrappedGift.fromGiftWrap(signer: reader, giftWrap: wrap)
        XCTAssertEqual(gift.sender(), agent.publicKey())
        let rumor = gift.rumor()
        XCTAssertEqual(rumor.kind().asU16(), HomeDataSpec.snapshotKind)
        XCTAssertEqual(rumor.createdAt().asSecs(), 1_798_500_000)
        XCTAssertEqual(rumor.tags().map { $0.toVec() }, [["v", "2"], ["wake", "9b2e"]])
        XCTAssertEqual(try DeviceEvents.decode(rumor.content()).device, snapshot.devices[0])

        XCTAssertThrowsError(try UnwrappedGift.fromGiftWrap(signer: second, giftWrap: wrap),
                             "a wrap for one reader does not open for another")
    }

    func testOwnersAndReadersBecomeHexPubkeys() throws {
        let npub = try reader.publicKey().toBech32()
        let hex = agent.publicKey().toHex()
        XCTAssertEqual(HomeDataEvents.hexPubkeys([npub, hex, "not-a-key"]), [reader.publicKey().toHex(), hex])
    }

    func testTheSnapshotCarriesItsReadersBesideItsOwners() throws {
        var withReaders = snapshot
        withReaders.readers = HomeDataEvents.hexPubkeys([try reader.publicKey().toBech32()])
        let wrap = try XCTUnwrap(HomeDataEvents.snapshotWraps(withReaders, answering: [],
                                                              readers: [reader.publicKey()], agent: agent).first)
        let content = try UnwrappedGift.fromGiftWrap(signer: reader, giftWrap: wrap).rumor().content()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        XCTAssertEqual(json["readers"] as? [String], [reader.publicKey().toHex()])
        XCTAssertEqual(json["owners"] as? [String], withReaders.owners)
        XCTAssertEqual(try DeviceEvents.decode(content), DeviceEventContent(snapshot: withReaders, device: withReaders.devices[0]))
    }

    func testAnAllowlistedReadersWakeIsAccepted() throws {
        let wake = try XCTUnwrap(HomeDataEvents.wake(in: wakeWrap(from: reader), agent: agent))
        XCTAssertEqual(wake.sender, reader.publicKey().toHex())
        XCTAssertTrue(wake.isAccepted(allowlist: [reader.publicKey().toHex()], now: Date()))
    }

    func testAStrangersWakeOpensButIsNotAccepted() throws {
        let stranger = Keys.generate()
        let wake = try XCTUnwrap(HomeDataEvents.wake(in: wakeWrap(from: stranger), agent: agent))
        XCTAssertFalse(wake.isAccepted(allowlist: [reader.publicKey().toHex()], now: Date()))
    }

    func testAWrapForSomeoneElseIsNoWake() throws {
        XCTAssertNil(HomeDataEvents.wake(in: try wakeWrap(from: reader, to: Keys.generate().publicKey()), agent: agent))
    }

    func testTheRelayListNamesEachRelay() throws {
        let relays = ["wss://relay.tollbooth-dpyc.org", "wss://relay.primal.net"]
        let event = try HomeDataEvents.relayList(relays, agent: agent)
        XCTAssertEqual(event.kind().asU16(), HomeDataSpec.relayListKind)
        XCTAssertEqual(event.author(), agent.publicKey())
        XCTAssertTrue(event.verify())
        XCTAssertEqual(event.tags().map { $0.toVec() }, relays.map { ["r", $0] })
    }

    /// A reader's wake, built the way SPEC.md says a reader builds one.
    func wakeWrap(from sender: Keys, to recipient: PublicKey? = nil) throws -> Event {
        let rumor = EventBuilder(kind: Kind(kind: HomeDataSpec.wakeKind), content: "")
            .tags(tags: [try Tag.parse(data: ["v", "1"])])
            .finalizeUnsigned(publicKey: sender.publicKey())
        let expiry = HomeDataEvents.timestamp(Date().addingTimeInterval(HomeDataSpec.wakeLifetime))
        return try HomeDataEvents.giftWrap(rumor, to: recipient ?? agent.publicKey(), from: sender,
                                           expiration: Tag.expiration(timestamp: expiry))
    }
}

