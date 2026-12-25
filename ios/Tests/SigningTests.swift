import CryptoKit
import SQLite3
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let key = Curve25519.Signing.PrivateKey()
private let body = "#FIRE 41.60000,-93.62500 | garage"

private func data(hex: String) -> Data {
    let digits = Array(hex)
    return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
}

final class DIA1Tests: XCTestCase {
    private struct Vectors: Decodable {
        struct Sample: Decodable { var text, companion: String; var observed: Int }
        var public_key, contact: String
        var reports: [Sample]
    }

    private func vectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "dia1-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testPublishedVectors() throws {
        let vectors = try vectors()
        XCTAssertEqual(DIA1.contact(from: vectors.contact)?.publicKey, data(hex: vectors.public_key))
        XCTAssertFalse(vectors.reports.isEmpty)
        for sample in vectors.reports {
            let proof = try XCTUnwrap(DIA1.check(data(hex: sample.companion)), sample.text)
            XCTAssertEqual(proof.publicKey, data(hex: vectors.public_key))
            XCTAssertEqual(proof.observedAt, Date(timeIntervalSince1970: Double(sample.observed)))
            XCTAssertTrue(DIA1.matches(sample.text, proof), sample.text)
            XCTAssertFalse(DIA1.matches(sample.text.replacingOccurrences(of: "Drill", with: "drill").replacingOccurrences(of: "drill", with: "dri1l"), proof))
        }
    }

    func testAnyFlippedByteFails() throws {
        let signed = try DIA1.sign(body, key: key, observedAt: now)
        for i in 0..<signed.companion.count {
            var bad = signed.companion
            bad[i] ^= 1
            XCTAssertNil(DIA1.check(bad), "byte \(i)")
        }
        XCTAssertNil(DIA1.check(signed.companion.dropLast()))
    }

    func testRoundTripAndLimits() throws {
        for text in [body, "#POWER NOLOC | Café ✓", "#ROAD -41.60,93.62"] {
            let signed = try DIA1.sign(text, key: key, observedAt: now)
            let proof = try XCTUnwrap(DIA1.check(signed.companion))
            XCTAssertTrue(DIA1.matches(signed.text, proof), text)
            XCTAssertEqual(DIA1.split(signed.text).body, text)
            XCTAssertEqual(signed.companion.count, 152)
            XCTAssertEqual(ReportParser().parse(signed.text), ReportParser().parse(text))
        }
        let head = "#FIRE NOLOC | "
        XCTAssertNoThrow(try DIA1.sign(head + String(repeating: "a", count: 127 - head.utf8.count), key: key))
        XCTAssertThrowsError(try DIA1.sign(head + String(repeating: "a", count: 128 - head.utf8.count), key: key))
    }

    func testOnlyStrictReportsAreSigned() {
        for text in ["hello", "#SOS NOLOC | x", "#FIRE HERE", "#FIRE 6th & University", "#FIRE 41.6,-93.625",
                     "#FIRE NOLOC | near 41.60,-93.62", "#FIRE +41.60,-93.62"] {
            XCTAssertThrowsError(try DIA1.sign(text, key: key), text)
        }
    }

    func testReadableKey() {
        XCTAssertEqual(DIA1.readable(Data([0xd7, 0x5a, 0x98, 0x01, 0x82])), "d75a 9801 82")
    }

    func testContacts() throws {
        let code = try DIA1.card(key, callsign: "Drill-1")
        XCTAssertEqual(DIA1.contact(from: code), DIA1.Contact(publicKey: key.publicKey.rawRepresentation, callsign: "Drill-1"))
        var tampered = code
        tampered.replaceSubrange(tampered.index(tampered.startIndex, offsetBy: 20)...tampered.index(tampered.startIndex, offsetBy: 20),
                                 with: code[code.index(code.startIndex, offsetBy: 20)] == "A" ? "B" : "A")
        XCTAssertNil(DIA1.contact(from: tampered))
        XCTAssertNil(DIA1.contact(from: code + "="))
        XCTAssertThrowsError(try DIA1.card(key, callsign: "two words"))
    }
}

final class SignedInboxTests: XCTestCase {
    private var store: Store!
    private var inbox: Inbox!
    private var signed: DIA1.Signed!

    override func setUpWithError() throws {
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
        signed = try DIA1.sign(body, key: key, observedAt: now.addingTimeInterval(-30))
    }

    private func deliver(_ data: Data) throws {
        guard case .packet(let packet) = try FromRadio(data) else { return XCTFail() }
        _ = try inbox.receive(packet, channel: dsm, now: now)
    }
    private func text(_ text: String? = nil, from: UInt32 = 7, id: UInt32 = 1) throws {
        try deliver(Sample.text(text ?? signed.text, from: from, id: id, at: UInt32(now.timeIntervalSince1970)))
    }
    private func companion(from: UInt32 = 7, id: UInt32 = 2, channel: UInt64 = 1, to: UInt32 = MeshPacket.broadcast) throws {
        try deliver(Sample.packet(port: 256, signed.companion, from: from, id: id, at: UInt32(now.timeIntervalSince1970),
                                  channel: channel, to: to))
    }
    private func only() throws -> Report {
        let all = try store.reports()
        XCTAssertEqual(all.count, 1)
        return try XCTUnwrap(all.first)
    }

    func testEitherOrderAndDuplicates() throws {
        for companionFirst in [true, false] {
            try setUpWithError()
            if companionFirst {
                try companion()
                XCTAssertTrue(try store.reports().isEmpty, "A companion alone makes no pin")
                try text()
            } else {
                try text()
                XCTAssertNil(try only().signer)
                try companion()
                try companion(id: 3)
            }
            XCTAssertEqual(try only().signer, .unknown)
            XCTAssertEqual(try only().signedAt, now.addingTimeInterval(-30))
            XCTAssertEqual(try only().text, signed.text)
            XCTAssertEqual(try only().details, "garage")
        }
    }

    func testWrongRadioChannelDirectOrAlteredStaysUnsigned() throws {
        try text()
        try companion(from: 8)
        try companion(channel: 0)
        try companion(to: 5)
        XCTAssertNil(try only().signerKey)
        try setUpWithError()
        try text(signed.text.replacingOccurrences(of: "garage", with: "school"))
        try companion()
        XCTAssertNil(try only().signerKey)
    }

    func testSigningChangesNoDecisionAndAReplayStaysDeclined() throws {
        try text()
        try store.decide(try only(), .declined)
        try companion()
        XCTAssertEqual(try only().verdict, .declined)
        try text(id: 50) // the same signed report, sent again as a new packet
        XCTAssertEqual(try only().verdict, .declined)
    }

    func testAnUnprovenIDHidesNothing() throws {
        try text(id: 1)
        try text(id: 2)
        XCTAssertEqual(try store.reports().count, 2)
    }

    func testContactsNameAndRevoke() throws {
        try text()
        try companion()
        let contact = DIA1.Contact(publicKey: key.publicKey.rawRepresentation, callsign: "Neighbor")
        try store.add(contact)
        XCTAssertEqual(try only().signer, .contact("Neighbor"))
        try store.revoke(contact.publicKey)
        try store.add(contact)
        XCTAssertEqual(try only().signer, .revoked("Neighbor"))
        try store.rememberMyKey(contact.publicKey)
        XCTAssertEqual(try only().signer, .revoked("Neighbor"), "Revoked wins")
    }

    func testAReplacedKeyStopsBeingMine() throws {
        try text()
        try companion()
        let old = key.publicKey.rawRepresentation
        try store.rememberMyKey(old)
        XCTAssertEqual(try only().signer, .me)
        for _ in 1...2 { try store.retireMyKey(old, callsign: "Me") }
        XCTAssertEqual(try only().signer, .revoked("Me"))
        try store.rememberMyKey(old)
        try store.add(DIA1.Contact(publicKey: old, callsign: "Me"))
        XCTAssertEqual(try only().signer, .revoked("Me"), "It can't come back")
        XCTAssertEqual(try store.contacts().count, 1)
    }

    func testASwitchCutShortIsFinishedLater() throws {
        let name = "KeySwitchTests", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let old = key.publicKey.rawRepresentation, new = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        try store.rememberMyKey(old)
        // The new key was never saved: the old one is still good, and stays good.
        KeySwitch.begin(from: old, callsign: "Me", in: defaults)
        try KeySwitch.finish(now: old, store: store, in: defaults)
        try KeySwitch.finish(now: new, store: store, in: defaults)
        XCTAssertFalse(try store.isRevoked(old))
        // It was saved, and the app stopped before retiring the old one.
        KeySwitch.begin(from: old, callsign: "Me", in: defaults)
        try KeySwitch.finish(now: new, store: store, in: defaults)
        XCTAssertTrue(try store.isRevoked(old))
        XCTAssertEqual(try store.contacts().map(\.callsign), ["Me"])
    }

    func testNothingSignedWithAReplacedKeyGoesOut() throws {
        let old = key.publicKey.rawRepresentation
        for state in [OutgoingState.waiting, .failed, .uncertain, .sending, .sent] {
            try setUpWithError()
            let outbox = Outbox(store: store)
            let id = try outbox.add(signed, channel: dsm, packet: 10, companionPacket: 11, now: now)
            try outbox.add(try DIA1.sign("#ROAD NOLOC | drill", key: .init(), observedAt: now), channel: dsm, packet: 20, companionPacket: 21, now: now)
            try outbox.add(.chat, "hello", channel: dsm, packet: 30, now: now)
            if state != .waiting {
                try outbox.begin(try XCTUnwrap(store.outgoing().first { $0.id == id }), from: 1, now: now)
                if state != .sending { try outbox.finish(packet: 10, state) }
            }
            try store.retireMyKey(old, callsign: "Me")
            let left = try store.outgoing()
            XCTAssertFalse(left.contains { $0.packet == 11 }, "\(state)")
            XCTAssertEqual(left.first { $0.packet == 10 }?.state,
                           [.uncertain: .dismissed, .sending: .sending, .sent: .sent][state], "\(state)")
            XCTAssertEqual(left.filter { $0.packet > 11 }.map(\.packet).sorted(), [20, 21, 30], "Others stay")
        }
    }

    func testASignatureMidHandoverIsNotSentAgainAfterReplacing() throws {
        let outbox = Outbox(store: store)
        let id = try outbox.add(signed, channel: dsm, packet: 10, companionPacket: 11, now: now)
        for packet: UInt32 in [10, 11] {
            try outbox.begin(try XCTUnwrap(store.outgoing().first { $0.packet == packet }), from: 1, now: now)
            if packet == 10 { try outbox.finish(packet: 10, .sent) }
        }
        try store.retireMyKey(key.publicKey.rawRepresentation, callsign: "Me")
        try outbox.finish(packet: 11, .failed)
        try outbox.retry(try XCTUnwrap(store.outgoing().first { $0.parent == id }).id, channels: [dsm], now: now)
        XCTAssertNil(try outbox.next(channels: [dsm], now: now))
    }

    func testCompanionFollowsItsReport() throws {
        let outbox = Outbox(store: store)
        try outbox.add(signed, channel: dsm, packet: 10, companionPacket: 11, now: now)
        try outbox.add(.chat, "hello", channel: dsm, packet: 12, now: now)
        func next(_ at: Date = now) throws -> Outgoing? { try outbox.next(channels: [dsm], now: at)?.item }
        XCTAssertEqual(try next()?.packet, 10)
        try outbox.begin(try XCTUnwrap(next()), from: 1, now: now)
        try outbox.finish(packet: 10, .uncertain)
        XCTAssertEqual(try next()?.packet, 12, "The signature waits while its report is in doubt")
        try outbox.retry(try store.outgoing()[0].id, channels: [dsm], now: now)
        try outbox.begin(try XCTUnwrap(next()), from: 1, now: now)
        let report = try XCTUnwrap(outbox.finish(packet: 10, .sent))
        XCTAssertEqual(try next(Date())?.kind == .companion, try next(Date())?.packet == 11)
        XCTAssertEqual(try outbox.next(channels: [dsm], now: now)?.item.data, signed.companion)
        try inbox.keep(report, from: 1)
        try store.rememberMyKey(key.publicKey.rawRepresentation)
        XCTAssertNil(try store.reports().first?.signerKey, "Not signed until the signature has gone")
        try outbox.begin(try XCTUnwrap(next(Date())), from: 1, now: now)
        try inbox.keepSignature(try XCTUnwrap(outbox.finish(packet: 11, .sent)), from: 1)
        XCTAssertEqual(try store.reports().first?.signer, .me)
    }

    func testASignatureThatDoesNotGoCanBeSeenAndSentAgain() throws {
        let outbox = Outbox(store: store)
        try outbox.add(signed, channel: dsm, packet: 10, companionPacket: 11, now: now)
        func companion() throws -> Outgoing { try XCTUnwrap(store.outgoing().first { $0.packet == 11 }) }
        try outbox.begin(try store.outgoing()[0], from: 1, now: now)
        try outbox.finish(packet: 10, .sent)
        // Stale
        XCTAssertTrue(try companion().isStale(at: now.addingTimeInterval(1000)))
        // Interrupted by a restart
        try outbox.begin(try companion(), from: 1, now: now)
        try Outbox(store: store).recover()
        XCTAssertEqual(try companion().state, .uncertain)
        // Sent again, with the same bytes and packet ID
        try outbox.retry(try companion().id, channels: [dsm], now: now)
        XCTAssertEqual(try outbox.next(channels: [dsm], now: now)?.item.packet, 11)
        XCTAssertEqual(try companion().data, signed.companion)
        // Refused
        try outbox.begin(try companion(), from: 1, now: now)
        try outbox.finish(packet: 11, .failed)
        try inbox.keepSignature(try companion(), from: 1)
        XCTAssertEqual(try companion().state, .failed)
        try store.removeCompanions(of: try store.outgoing()[0].id)
        XCTAssertEqual(try store.outgoing().count, 1)
    }

    func testDeletingAReportDeletesItsSignature() throws {
        let outbox = Outbox(store: store)
        try outbox.add(signed, channel: dsm, packet: 10, companionPacket: 11, now: now)
        try store.remove(try store.outgoing()[0])
        XCTAssertTrue(try store.outgoing().isEmpty)
    }

    /// The database build 2 left on a phone.
    func testDatabaseFromBuild2Upgrades() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE messages(from_node INTEGER, packet INTEGER, channel TEXT, text TEXT, received_at REAL, \
            radio_signed INTEGER, PRIMARY KEY(from_node, packet));
            CREATE TABLE reports(id INTEGER PRIMARY KEY, from_node INTEGER, packet INTEGER, tag TEXT, details TEXT, \
            said_here INTEGER, latitude REAL, longitude REAL, review_reason TEXT, place_note TEXT, UNIQUE(from_node, packet), \
            FOREIGN KEY(from_node, packet) REFERENCES messages(from_node, packet));
            CREATE TABLE nodes(number INTEGER PRIMARY KEY, long_name TEXT, short_name TEXT);
            CREATE TABLE decisions(from_node INTEGER, packet INTEGER, verdict TEXT, note TEXT, latitude REAL, longitude REAL, \
            decided_at REAL, PRIMARY KEY(from_node, packet));
            CREATE TABLE outgoing(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, channel TEXT, public_ok INTEGER, packet INTEGER, \
            text TEXT, state TEXT, created_at REAL, approved_at REAL, from_node INTEGER);
            CREATE TABLE sends(at REAL);
            INSERT INTO messages VALUES(7, 1, 'DSM', '#FIRE 41.6,-93.625 | old', 1800000000, 0);
            INSERT INTO reports(from_node, packet, tag, details, said_here, latitude, longitude) VALUES(7, 1, 'FIRE', 'old', 0, 41.6, -93.625);
            INSERT INTO decisions(from_node, packet, verdict) VALUES(7, 1, 'verified');
            INSERT INTO outgoing(kind, channel, public_ok, packet, text, state, created_at, approved_at) \
            VALUES('chat', 'DSM', 0, 5, 'queued', 'waiting', 1800000000, 1800000000);
            PRAGMA user_version = 2;
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let upgraded = try Store(url: url)
        XCTAssertEqual(try upgraded.reports().first?.verdict, .verified)
        XCTAssertEqual(try upgraded.outgoing().map(\.text), ["queued"])
        XCTAssertNil(try upgraded.outgoing().first?.data)
    }
}

final class IdentityBackupTests: XCTestCase {
    private struct Vector: Decodable { var passphrase_typed, callsign, private_key_hex, public_key_hex, file_hex: String }

    private func vector() throws -> Vector {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "identity-backup-vector", withExtension: "json"))
        return try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
    }
    private func fails(_ file: Data, _ phrase: String, as wanted: IdentityBackup.Failure, line: UInt = #line) {
        XCTAssertThrowsError(try IdentityBackup.open(file, passphrase: phrase), line: line) {
            XCTAssertEqual("\($0)", "\(wanted)", line: line)
        }
    }

    func testOpensTheSharedFile() throws {
        let vector = try vector(), file = data(hex: vector.file_hex)
        // Typed with a combining accent or a single character, it's the same passphrase.
        for phrase in [vector.passphrase_typed, vector.passphrase_typed.precomposedStringWithCanonicalMapping] {
            let contents = try IdentityBackup.open(file, passphrase: phrase)
            XCTAssertEqual(contents.callsign, vector.callsign)
            XCTAssertEqual(contents.key.rawRepresentation, data(hex: vector.private_key_hex))
            XCTAssertEqual(contents.key.publicKey.rawRepresentation, data(hex: vector.public_key_hex))
        }
    }

    func testRoundTripIsFreshEachTime() throws {
        let contents = IdentityBackup.Contents(key: key, callsign: "A")
        let first = try IdentityBackup.seal(contents, passphrase: "twelve chars"), second = try IdentityBackup.seal(contents, passphrase: "twelve chars")
        XCTAssertEqual(first.count, 89)
        XCTAssertNotEqual(first[12..<40], second[12..<40])
        XCTAssertNil(first.range(of: key.rawRepresentation))
        XCTAssertEqual(try IdentityBackup.open(second, passphrase: "twelve chars").key.rawRepresentation, key.rawRepresentation)
        let long = try IdentityBackup.seal(.init(key: key, callsign: String(repeating: "z", count: 24)), passphrase: "twelve chars")
        XCTAssertEqual(long.count, 112)
        XCTAssertEqual(try IdentityBackup.open(long, passphrase: "twelve chars").callsign.count, 24)
    }

    func testRefusesDamageAndWrongPassphrases() throws {
        let vector = try vector(), file = data(hex: vector.file_hex), phrase = vector.passphrase_typed
        fails(file, "not the passphrase", as: .cannotOpen)
        fails(file, phrase + " ", as: .cannotOpen)
        for place in [12, 28, 40, file.count - 1] { // salt, nonce, contents, tag
            var bad = file
            bad[place] ^= 1
            fails(bad, phrase, as: .cannotOpen)
        }
        var weak = file, slow = file
        weak.replaceSubrange(8..<12, with: [0, 0, 0, 1])
        slow.replaceSubrange(8..<12, with: [255, 255, 255, 255])
        for bad in [Data(), file.prefix(88), file + Data(count: 16), Data("DIABACK2".utf8) + file.dropFirst(8), weak, slow] {
            fails(bad, phrase, as: .notABackup)
        }
        XCTAssertThrowsError(try IdentityBackup.seal(.init(key: key, callsign: "Me"), passphrase: "eleven char"))
    }
}
