import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_798_200_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)

final class ReportsFileTests: XCTestCase {
    private struct Vectors: Decodable {
        struct File: Decodable { var name, file: String; var kept, skipped: Int; var signedPackets: [UInt32] }
        var files: [File]
        var refuse: [String]
    }

    private var vectors: Vectors!
    private var store: Store!
    private var inbox: Inbox!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reports-file-vectors", withExtension: "json"))
        vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        fresh()
    }

    private func fresh() {
        store = try! Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
    }

    private func hear(_ text: String, from: UInt32, packet: UInt32, at: Date = now, port: Int = MeshPacket.Port.text, payload: Data? = nil) throws {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (from, MeshPacket.broadcast, 1, packet, port, payload ?? Data(text.utf8))
        _ = try inbox.receive(heard, channel: dsm, now: at)
    }

    private func file(_ messages: [ReportsFile.Message]) -> ReportsFile { ReportsFile(channel: "Theirs", made: now, messages: messages) }
    private func message(_ text: String, from: UInt32 = 5, packet: UInt32 = 1, heard: Date = now, companion: Data? = nil) -> ReportsFile.Message {
        .init(from: from, packet: packet, heard: heard, text: text, companion: companion)
    }
    private var good: ReportsFile { try! ReportsFile(Data(vectors.files[0].file.utf8)) }

    func testSharedExamples() throws {
        for example in vectors.files {
            fresh()
            let outcome = try inbox.add(try ReportsFile(Data(example.file.utf8)), channel: "DSM", now: now)
            XCTAssertEqual(outcome.added, example.kept, example.name)
            XCTAssertEqual(outcome.skipped, example.skipped, example.name)
            XCTAssertEqual(outcome.signed, example.signedPackets.count, example.name)
            let reports = try store.reports()
            let signed = reports.filter { $0.signerKey != nil }.map(\.packet) + reports.flatMap(\.followUps).filter { $0.signerKey != nil }.map(\.key.packet)
            XCTAssertEqual(Set(signed), Set(example.signedPackets), example.name)
            XCTAssertTrue(reports.allSatisfy { $0.fromFile && $0.source == .unsigned }, example.name)
        }
        for bad in vectors.refuse { XCTAssertThrowsError(try ReportsFile(Data(bad.utf8)), bad) }
        XCTAssertThrowsError(try ReportsFile(Data(count: ReportsFile.maxBytes + 1)))
        let many = try file((1...5001).map { message("#INFO NOLOC | a", packet: UInt32($0)) }).encoded()
        XCTAssertThrowsError(try ReportsFile(many))
    }

    func testThereAndBack() throws {
        _ = try inbox.add(good, channel: "DSM", now: now)
        // Only what's proven is handed on again: the two unsigned ones were just someone's word.
        let handed = try store.shareable(channel: "DSM", since: .distantPast)
        XCTAssertEqual(Set(handed.map(\.packet)), [0x9f8e7d6c, 7001])
        XCTAssertTrue(handed.allSatisfy { $0.companion?.count == 152 })
        let read = try ReportsFile(file(handed).encoded())
        XCTAssertEqual(read.messages, handed)
        XCTAssertEqual(read.channel, "Theirs")
        fresh()
        XCTAssertEqual(try inbox.add(read, channel: "Mine", now: now).signed, 2)
        XCTAssertEqual(try store.reports().first?.followUps.count, 1)
        XCTAssertEqual(try inbox.add(read, channel: "Mine", now: now), .init(added: 0, alreadyHere: 2, skipped: 0, signed: 0))
    }

    func testLeavesPrivateThingsOut() throws {
        try hear("hello all", from: 5, packet: 1)
        try hear("#ROAD NOLOC | kept", from: 5, packet: 2)
        try hear("#ROAD NOLOC | declined", from: 5, packet: 3)
        try hear("#ROAD NOLOC | old", from: 5, packet: 4, at: now.addingTimeInterval(-7200))
        let reports = try store.reports()
        try store.decide(try XCTUnwrap(reports.first { $0.packet == 3 }), .declined)
        let kept = try XCTUnwrap(reports.first { $0.packet == 2 })
        try store.decide(kept, .verified, note: "SECRET NOTE")
        try store.pin(kept, at: Coordinate(latitude: 41.123, longitude: -93.456))
        try store.rename(5, long: "SECRET NAME", short: "S")
        let handed = try store.shareable(channel: "DSM", since: now.addingTimeInterval(-3600))
        XCTAssertEqual(handed.map(\.packet), [2])
        let text = String(decoding: try file(handed).encoded(), as: UTF8.self)
        for word in ["SECRET", "hello", "41.123", "verified"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testRadioCopyReplacesTheFilesCopy() throws {
        _ = try inbox.add(file([message("#ROAD 41.60,-93.60 | forged"), message("#INFO 41.60,-93.60 | same", packet: 2),
                                message("#FIRE HERE smoke", packet: 3)]), channel: "DSM", now: now)
        for report in try store.reports() { try store.decide(report, .verified) }
        try hear("#ROAD 41.70,-93.70 | real", from: 5, packet: 1)
        try hear("#INFO 41.60,-93.60 | same", from: 5, packet: 2)
        let reports = try store.reports()
        XCTAssertEqual(reports.count, 3)
        let real = try XCTUnwrap(reports.first { $0.packet == 1 })
        XCTAssertEqual(real.details, "real")
        XCTAssertFalse(real.fromFile)
        XCTAssertNil(real.verdict, "The decision was about other words")
        let same = try XCTUnwrap(reports.first { $0.packet == 2 })
        XCTAssertFalse(same.fromFile)
        XCTAssertEqual(same.verdict, .verified)
        XCTAssertNil(reports.first { $0.packet == 3 }?.coordinate, "HERE needs a person")
    }

    func testFileNeverReplacesWhatTheRadioHeard() throws {
        try hear("#ROAD 41.60,-93.60 | real", from: 5, packet: 1)
        let outcome = try inbox.add(file([message("#ROAD 41.70,-93.70 | forged")]), channel: "DSM", now: now)
        XCTAssertEqual(outcome, .init(added: 0, alreadyHere: 1, skipped: 0, signed: 0))
        XCTAssertEqual(try store.reports().first?.details, "real")
        XCTAssertEqual(try store.reports().first?.fromFile, false)
        // Nor one of ours that is still on its way out.
        let outbox = Outbox(store: store)
        try outbox.add(.report, "#INFO NOLOC | mine", channel: dsm, packet: 9, now: now)
        try outbox.begin(try XCTUnwrap(store.outgoing().first), from: 77, now: now)
        XCTAssertEqual(try inbox.add(file([message("#INFO NOLOC | forged", from: 77, packet: 9)]), channel: "DSM", now: now).alreadyHere, 1)
        XCTAssertEqual(try store.reports().count, 1)
    }

    func testFileCanSupplyALostSignature() throws {
        let signed = good.messages[0]
        try hear(signed.text, from: signed.from, packet: signed.packet)
        XCTAssertNil(try store.reports().first?.signerKey)
        _ = try inbox.add(good, channel: "DSM", now: now)
        let report = try XCTUnwrap(store.reports().first { $0.packet == signed.packet })
        XCTAssertNotNil(report.signerKey)
        XCTAssertFalse(report.fromFile)
    }

    func testBackdatedCopyDoesNotHideTheOneHeard() throws {
        let signed = good.messages[0]
        _ = try inbox.add(file([message(signed.text, from: 99, packet: 5, heard: now.addingTimeInterval(-86400), companion: signed.companion)]),
                          channel: "DSM", now: now)
        try hear(signed.text, from: signed.from, packet: signed.packet)
        try hear("", from: signed.from, packet: 900, port: DIA1.port, payload: signed.companion)
        let reports = try store.reports()
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.packet, signed.packet)
        XCTAssertEqual(reports.first?.fromFile, false)
    }

    func testHeardInTheFutureBecomesNow() throws {
        _ = try inbox.add(file([message("#INFO NOLOC | later", heard: now.addingTimeInterval(1_000_000))]), channel: "DSM", now: now)
        XCTAssertEqual(try store.reports().first?.observedAt, now)
    }

    func testUnsignedFromAFileIsNoSource() throws {
        _ = try inbox.add(file([message("#ROAD 41.60,-93.60 | a", from: 5), message("#ROAD 41.60,-93.60 | b", from: 6, packet: 2)]), channel: "DSM", now: now)
        try hear("#ROAD 41.60,-93.60 | c", from: 7, packet: 3)
        let count = SourceCount(try store.reports())
        XCTAssertEqual(count.total, 1)
        XCTAssertEqual(count.label, "1 source: 1 unsigned. Not counted: 2 unsigned from a file")
    }

    func testRevokedKeyStaysRevoked() throws {
        let key = try XCTUnwrap(good.messages[0].companion.flatMap(DIA1.check)).publicKey
        try store.add(DIA1.Contact(publicKey: key, callsign: "Lost"))
        try store.revoke(key)
        _ = try inbox.add(good, channel: "DSM", now: now)
        XCTAssertEqual(try store.reports().first { $0.signerKey != nil }?.signer, .revoked("Lost"))
    }
}
