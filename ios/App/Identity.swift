import CryptoKit
import Foundation
import Security

/// This phone's signing key. It's kept in the Keychain, never leaves this phone, and isn't in backups.
/// It can outlast deleting the app.
struct Identity {
    var key: Curve25519.Signing.PrivateKey
    var callsign: String

    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "com.jayfruechte.decentralia.identity"]

    /// Nil only when there's no key. Any other trouble reading it throws, so it's never mistaken for none.
    static func load() throws -> Identity? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecReturnAttributes as String] = true
        var result: AnyObject?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data,
              let callsign = item[kSecAttrAccount as String] as? String else { throw failure(status) }
        return Identity(key: try .init(rawRepresentation: data), callsign: callsign)
    }

    /// Makes a new key, replacing any old one. Contacts have to exchange codes again.
    static func create(callsign: String) throws -> Identity {
        guard DIA1.isCallsign(callsign) else { throw DIA1.Failure.notSignable }
        let identity = Identity(key: .init(), callsign: callsign)
        var values: [String: Any] = [kSecAttrAccount as String: callsign,
                                     kSecValueData as String: identity.key.rawRepresentation,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        // Changed in place, so a failure leaves the old key where it was.
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            values.merge(query) { new, _ in new }
            status = SecItemAdd(values as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
        return identity
    }

    private static func failure(_ status: OSStatus) -> NSError { NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
}
