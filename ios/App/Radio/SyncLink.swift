import CryptoKit
import Foundation
import Network
import Security

/// Where the desktop is and the key that proves it. Kept in the Keychain, out of iCloud and backups.
struct SyncPairing: Codable, Equatable {
    var host: String
    var port: UInt16
    var key: Data
    /// The key came from a code on the desktop's screen and works once.
    var isCode = false

    static let prefix = "DIS1:"

    init(host: String, port: UInt16, key: Data) { (self.host, self.port, self.key) = (host, port, key) }

    /// Reads `DIS1:192.168.1.20:4404:<secret>`. Only an address on the owner's own network will do.
    init(code: String) throws {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "DIS1", let port = UInt16(parts[2]), port > 0, Self.isPrivate(parts[1]),
              parts[3].utf8.count == 43, !parts[3].contains(where: { "+/=".contains($0) }),
              let key = Data(base64Encoded: parts[3].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="),
              key.count == 32 else { throw SyncFailure.badCode }
        self.init(host: parts[1], port: port, key: key)
        isCode = true
    }

    static func isPrivate(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
    }

    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "com.jayfruechte.decentralia.sync"]

    static func load() -> SyncPairing? {
        var search = query
        search[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SyncPairing.self, from: data)
    }

    func save() throws {
        var values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            values.merge(Self.query) { new, _ in new }
            status = SecItemAdd(values as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SyncFailure.keychain }
    }

    static func forget() { SecItemDelete(query as CFDictionary) }
}

/// The keys for one connection.
struct SyncKeys {
    static let magic = Data("DIASYNC1".utf8)
    var toDesktop, toPhone, lasting: SymmetricKey
    private var desktopProof, phoneProof: SymmetricKey
    private var transcript: Data

    static func hello(_ psk: Data, isCode: Bool, publicKey: Data) -> Data {
        magic + [isCode ? 0 : 1] + SHA256.hash(data: magic + Data(" id".utf8) + psk).prefix(8) + publicKey
    }

    init(psk: Data, privateKey: Curve25519.KeyAgreement.PrivateKey, hello: Data, desktopKey: Data) throws {
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: desktopKey)).withUnsafeBytes { Data($0) }
        guard shared.contains(where: { $0 != 0 }) else { throw SyncFailure.wrongDesktop }
        transcript = hello + desktopKey
        let raw = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared + psk), salt: Data(SHA256.hash(data: transcript)),
                                         info: Self.magic + Data(" keys".utf8), outputByteCount: 160).withUnsafeBytes { Data($0) }
        let keys = (0..<5).map { SymmetricKey(data: raw[($0 * 32)..<($0 * 32 + 32)]) }
        (toDesktop, toPhone, desktopProof, phoneProof, lasting) = (keys[0], keys[1], keys[2], keys[3], keys[4])
    }

    func isDesktop(_ proof: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: transcript, using: desktopProof)
    }
    var proof: Data { Data(HMAC<SHA256>.authenticationCode(for: transcript, using: phoneProof)) }

    static let largest = 8_000_000

    private static func nonce(_ count: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: count.bigEndian) { Data($0) })
    }
    static func seal(_ plain: Data, _ key: SymmetricKey, count: UInt64) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: nonce(count))
        let body = box.ciphertext + box.tag
        guard body.count <= largest else { throw SyncFailure.unreadable }
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }
    static func open(_ body: Data, _ key: SymmetricKey, count: UInt64) throws -> Data {
        guard body.count >= 16 else { throw SyncFailure.unreadable }
        do {
            return try AES.GCM.open(.init(nonce: nonce(count), ciphertext: body.dropLast(16), tag: body.suffix(16)), using: key)
        } catch { throw SyncFailure.unreadable }
    }
}

/// One encrypted connection to the desktop.
final class SyncLink: SyncPeer {
    private let pairing: SyncPairing
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "sync")
    private let wait: TimeInterval
    private var keys: SyncKeys!
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    /// The key for next time. Safe to keep once the desktop has answered something.
    private var lasting: SyncPairing?
    var onPaired: ((SyncPairing) throws -> Void)?

    init(_ pairing: SyncPairing, wait: TimeInterval = 15) {
        self.pairing = pairing
        self.wait = wait
        let parameters = NWParameters.tcp
        // The desktop is on the owner's own network. Never look for it over cellular.
        parameters.prohibitedInterfaceTypes = [.cellular]
        connection = NWConnection(host: .init(pairing.host), port: .init(integerLiteral: pairing.port), using: parameters)
    }

    func close() { connection.cancel() }

    func open() async throws {
        try await connect()
        let mine = Curve25519.KeyAgreement.PrivateKey()
        let hello = SyncKeys.hello(pairing.key, isCode: pairing.isCode, publicKey: mine.publicKey.rawRepresentation)
        try await write(hello)
        let reply: Data
        // It hangs up without a word when it doesn't know the key.
        do { reply = try await read(64) } catch { throw SyncFailure.refused }
        keys = try SyncKeys(psk: pairing.key, privateKey: mine, hello: hello, desktopKey: reply.prefix(32))
        guard keys.isDesktop(reply.suffix(32)) else { throw SyncFailure.wrongDesktop }
        try await write(keys.proof)
        if pairing.isCode {
            lasting = SyncPairing(host: pairing.host, port: pairing.port, key: keys.lasting.withUnsafeBytes { Data($0) })
        }
    }

    // MARK: Messages

    private struct Kind: Codable { var type: String }

    private func ask(_ message: some Encodable) async throws -> Data {
        try await write(try SyncKeys.seal(JSONEncoder().encode(message), keys.toDesktop, count: sent))
        sent += 1
        let size = try await read(4).reduce(0) { $0 << 8 | Int($1) }
        guard (16...SyncKeys.largest).contains(size) else { throw SyncFailure.unreadable }
        let reply = try SyncKeys.open(await read(size), keys.toPhone, count: received)
        received += 1
        if let paired = lasting {
            try onPaired?(paired)
            lasting = nil
        }
        return reply
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw SyncFailure.unreadable }
    }

    func state() async throws -> Sync.DesktopState {
        let reply = try await ask(Kind(type: "get"))
        guard try decode(Kind.self, reply).type == "state" else { throw SyncFailure.unreadable }
        return try decode(Sync.DesktopState.self, reply)
    }

    func apply(_ changes: Sync.Changes) async throws -> Sync.Applied? {
        let reply = try await ask(changes)
        switch try decode(Kind.self, reply).type {
        case "stale": return nil
        case "applied": return try decode(Sync.Applied.self, reply)
        default: throw SyncFailure.unreadable
        }
    }

    func unpair() async throws { _ = try await ask(Kind(type: "unpair")) }

    // MARK: Bytes

    /// Runs one step. Taking too long closes the connection, which ends the step.
    private func step<T>(_ start: @escaping (@escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, Error>) in
            queue.async { [self] in
                var waiting: CheckedContinuation<T, Error>? = done
                let late = DispatchWorkItem { [connection] in
                    connection.cancel()
                    waiting?.resume(throwing: SyncFailure.noAnswer)
                    waiting = nil
                }
                queue.asyncAfter(deadline: .now() + wait, execute: late)
                start { result in // always on the queue
                    late.cancel()
                    waiting?.resume(with: result)
                    waiting = nil
                }
            }
        }
    }

    private func connect() async throws {
        try await step { [self] (done: @escaping (Result<Void, Error>) -> Void) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: done(.success(()))
                case .failed, .cancelled, .waiting(.posix(.ECONNREFUSED)): done(.failure(SyncFailure.noAnswer))
                default: break // it can be waiting for the owner to allow the local network
                }
            }
            connection.start(queue: queue)
        }
    }

    private func write(_ data: Data) async throws {
        try await step { [self] (done: @escaping (Result<Void, Error>) -> Void) in
            connection.send(content: data, completion: .contentProcessed { error in
                done(error == nil ? .success(()) : .failure(SyncFailure.noAnswer))
            })
        }
    }

    private func read(_ count: Int) async throws -> Data {
        try await step { [self] (done: @escaping (Result<Data, Error>) -> Void) in more(Data(), count, done) }
    }

    private func more(_ got: Data, _ count: Int, _ done: @escaping (Result<Data, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(count - got.count, 65536)) { [self] data, _, ended, error in
            let got = got + (data ?? Data())
            if got.count == count { return done(.success(got)) }
            guard error == nil, !ended else { return done(.failure(SyncFailure.noAnswer)) }
            more(got, count, done)
        }
    }
}

extension Sync.Applied: Decodable {
    private enum Key: CodingKey { case counter, skipped }
    private enum Skipped: Decodable {
        case review(Int64), mark(String)
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let id = try? value.decode(Int64.self) { self = .review(id) } else { self = .mark(try value.decode(String.self)) }
        }
    }
    /// `skipped` mixes review numbers and mark IDs.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(counter: try values.decode(Int.self, forKey: .counter))
        for item in try values.decode([Skipped].self, forKey: .skipped) {
            switch item {
            case .review(let id): reviews.insert(id)
            case .mark(let uid): marks.insert(uid)
            }
        }
    }
}
