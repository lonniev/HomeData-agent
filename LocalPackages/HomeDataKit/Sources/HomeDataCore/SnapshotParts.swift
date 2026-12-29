import Foundation

/// One kind 4360 rumor's tags and content, ready to seal and wrap.
public struct SnapshotPart: Equatable, Sendable {
    public let tags: [[String]]
    public let content: String
}

public enum SnapshotPartsError: Error, Equatable {
    /// One device alone is too big for a wrap, so no split can carry it.
    case deviceTooLarge(deviceID: String)
}

/// Splits a snapshot into parts that each fit one gift wrap (SPEC.md, "Rumor tags").
///
/// The tightest NIP-44 limit is the outer one: the wrap encrypts the seal, and
/// the seal carries the rumor already encrypted and base64-encoded. So a part
/// fits when the seal it makes stays within 65,535 bytes.
public enum SnapshotParts {
    public static func split(_ snapshot: Snapshot, answering wakeIDs: [String]) throws -> [SnapshotPart] {
        // Measure with the widest `part` tag any split of this snapshot can need.
        let widest = max(snapshot.devices.count, 1)
        let measureTags = HomeDataSpec.snapshotTags(part: widest, of: widest, answering: wakeIDs)

        var groups: [[Device]] = []
        var current: [Device] = []
        for device in snapshot.devices {
            if try fits(snapshot, current + [device], tags: measureTags) {
                current.append(device)
                continue
            }
            guard !current.isEmpty, try fits(snapshot, [device], tags: measureTags) else {
                throw SnapshotPartsError.deviceTooLarge(deviceID: device.deviceID)
            }
            groups.append(current)
            current = [device]
        }
        groups.append(current)

        return try groups.enumerated().map { index, devices in
            var part = snapshot
            part.devices = devices
            return SnapshotPart(
                tags: HomeDataSpec.snapshotTags(part: index + 1, of: groups.count, answering: wakeIDs),
                content: try SnapshotJSON.encode(part)
            )
        }
    }

    private static func fits(_ snapshot: Snapshot, _ devices: [Device], tags: [[String]]) throws -> Bool {
        var part = snapshot
        part.devices = devices
        let content = try SnapshotJSON.encode(part)
        return NIP44.sealBytes(rumorBytes: try rumorBytes(content: content, tags: tags)) <= NIP44.maxPlaintextBytes
    }

    /// The rumor's serialized size, with its content escaped as a JSON string.
    static func rumorBytes(content: String, tags: [[String]]) throws -> Int {
        let encoder = JSONEncoder()
        return try encoder.encode(content).count + encoder.encode(tags).count + NIP44.rumorEnvelopeBytes
    }
}

/// NIP-44 v2 sizes. Pure arithmetic from the NIP; no cryptography here.
enum NIP44 {
    static let maxPlaintextBytes = 65_535
    /// A bound on a rumor's fields besides tags and content: id and pubkey (64 hex
    /// each), created_at, kind and the JSON keys.
    static let rumorEnvelopeBytes = 256
    /// A bound on a seal's fields besides its content: id, pubkey, sig (128 hex),
    /// created_at, kind, empty tags and the JSON keys.
    static let sealEnvelopeBytes = 512

    /// `calc_padded_len` from NIP-44.
    static func paddedLength(_ unpadded: Int) -> Int {
        guard unpadded > 32 else { return 32 }
        let nextPower = 1 << (Int.bitWidth - (unpadded - 1).leadingZeroBitCount)
        let chunk = nextPower <= 256 ? 32 : nextPower / 8
        return chunk * ((unpadded - 1) / chunk + 1)
    }

    /// The base64 payload length for a plaintext: version (1), nonce (32),
    /// length prefix (2) and padded plaintext, then the MAC (32).
    static func payloadLength(plaintextBytes: Int) -> Int {
        let raw = 1 + 32 + 2 + paddedLength(plaintextBytes) + 32
        return 4 * ((raw + 2) / 3)
    }

    /// The serialized seal that carries a rumor of this size.
    static func sealBytes(rumorBytes: Int) -> Int {
        sealEnvelopeBytes + payloadLength(plaintextBytes: rumorBytes)
    }
}
