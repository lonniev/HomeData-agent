import Foundation
import NostrSDK
import Security

/// The agent's own Nostr key (SPEC.md, "Keys"): made on first launch, kept in
/// this device's Keychain, never synced and never shown. Only its npub leaves.
public enum AgentKey {
    static let service = "HomeData agent Nostr key"
    static let account = "agent"

    public static func loadOrCreate() throws -> Keys {
        if let secret = try storedSecret() {
            return try Keys.parse(secretKey: secret)
        }
        let keys = Keys.generate()
        try store(keys.secretKey().toHex())
        return keys
    }

    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    private static func storedSecret() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    private static func store(_ secret: String) throws {
        var attributes = item
        attributes[kSecValueData as String] = Data(secret.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

/// The Keychain refused, and says why by its status code.
public struct KeychainError: Error, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain status \(status)"
    }
}
