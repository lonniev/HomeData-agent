import Crypto
import Foundation

/// SPEC.md's `device_id`: uuid5 of the accessory's HomeKit identifier.
public enum DeviceID {
    /// HomeData devices, fixed forever.
    public static let namespace = UUID(uuidString: "fea8924a-0e53-4e8d-a915-f8255385ddcf")!

    /// `uuid5(namespace, "homekit:" + uniqueIdentifier)`, lowercase and hyphenated.
    public static func forAccessory(_ uniqueIdentifier: UUID) -> String {
        uuid5(namespace: namespace, name: "homekit:" + uniqueIdentifier.uuidString.lowercased())
    }

    /// RFC 4122 name-based UUID, version 5 (SHA-1).
    static func uuid5(namespace: UUID, name: String) -> String {
        let input = withUnsafeBytes(of: namespace.uuid) { Array($0) } + Array(name.utf8)
        var b = Array(Insecure.SHA1.hash(data: input).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        let uuid = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                               b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        return uuid.uuidString.lowercased()
    }
}
