import CommonCrypto
import CryptoKit
import Foundation

/// The encrypted file that carries a signing key to another device. See docs/message-format/identity-backup.md.
enum IdentityBackup {
    struct Contents {
        var key: Curve25519.Signing.PrivateKey
        var callsign: String
    }

    enum Failure: LocalizedError {
        case passphraseLength, notABackup, cannotOpen, cannotMake

        var errorDescription: String? {
            switch self {
            case .passphraseLength: "Use a passphrase of 12 to 256 characters."
            case .notABackup: "That isn't a Decentral IA identity backup, or it's damaged."
            case .cannotOpen: "The passphrase is wrong, or the file is damaged."
            case .cannotMake: "The backup couldn't be made."
            }
        }
    }

    static let fileName = "Decentral IA identity.diakey"
    static let sizes = 89...112
    private static let magic = Data("DIABACK1".utf8)
    private static let rounds: UInt32 = 600_000
    /// A file can't make this phone work for minutes, or pass off a weak lock.
    private static let allowedRounds: ClosedRange<UInt32> = 600_000...5_000_000
    private static let headerSize = 40

    static func isLongEnough(_ passphrase: String) -> Bool {
        (12...256).contains(passphrase.precomposedStringWithCanonicalMapping.unicodeScalars.count)
    }

    /// Slow on purpose, so call it off the main thread.
    static func seal(_ contents: Contents, passphrase: String) throws -> Data {
        guard isLongEnough(passphrase) else { throw Failure.passphraseLength }
        guard DIA1.isCallsign(contents.callsign) else { throw Failure.cannotMake }
        var random = SystemRandomNumberGenerator()
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
        let nonce = AES.GCM.Nonce()
        let header = magic + withUnsafeBytes(of: rounds.bigEndian) { Data($0) } + salt + Data(nonce)
        let box = try AES.GCM.seal(contents.key.rawRepresentation + Data(contents.callsign.utf8),
                                   using: try derive(passphrase, salt: salt, rounds: rounds), nonce: nonce, authenticating: header)
        return header + box.ciphertext + box.tag
    }

    /// Slow on purpose, so call it off the main thread.
    static func open(_ file: Data, passphrase: String) throws -> Contents {
        let file = Data(file) // a slice keeps its old indices
        guard looksRight(file) else { throw Failure.notABackup }
        let header = file.prefix(headerSize)
        let secret: Data
        do {
            let box = try AES.GCM.SealedBox(nonce: .init(data: header[28..<40]), ciphertext: file[headerSize..<file.count - 16], tag: file.suffix(16))
            secret = try AES.GCM.open(box, using: try derive(passphrase, salt: header[12..<28], rounds: rounds(in: file)), authenticating: header)
        } catch {
            throw Failure.cannotOpen
        }
        guard let callsign = String(data: secret.dropFirst(32), encoding: .ascii), DIA1.isCallsign(callsign),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: secret.prefix(32)) else { throw Failure.notABackup }
        return Contents(key: key, callsign: callsign)
    }

    /// Whether it's worth asking for the passphrase.
    static func looksRight(_ file: Data) -> Bool {
        sizes.contains(file.count) && file.starts(with: magic) && allowedRounds.contains(rounds(in: file))
    }

    private static func rounds(in file: Data) -> UInt32 {
        file.dropFirst(8).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func derive(_ passphrase: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        let phrase = Array(passphrase.precomposedStringWithCanonicalMapping.utf8), salt = Array(salt)
        var key = [UInt8](repeating: 0, count: 32)
        let status = phrase.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes.bindMemory(to: CChar.self).baseAddress, phrase.count,
                                 salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count)
        }
        guard status == kCCSuccess else { throw Failure.cannotMake }
        return SymmetricKey(data: key)
    }
}
