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

    static func load() -> Identity? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecReturnAttributes as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data,
              let callsign = item[kSecAttrAccount as String] as? String,
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else { return nil }
        return Identity(key: key, callsign: callsign)
    }

    /// Makes a new key, replacing any old one. Contacts have to exchange codes again.
    static func create(callsign: String) throws -> Identity {
        guard DIA1.isCallsign(callsign) else { throw DIA1.Failure.notSignable }
        let identity = Identity(key: .init(), callsign: callsign)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecAttrAccount as String] = callsign
        item[kSecValueData as String] = identity.key.rawRepresentation
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return identity
    }
}
