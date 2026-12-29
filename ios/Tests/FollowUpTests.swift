import CryptoKit
import SQLite3
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_798_200_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let other = RadioChannel(index: 2, name: "Other", isPrimary: false, isPrivate: true)
private let node: UInt32 = 0xda5a1234

final class FollowUpTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Original: Decodable { var from, packet: UInt32; var text, companion, reportID: String }
        struct Valid: Decodable { var text, word, tag, reference, details: String; var companion, signer: String?; var observed: Double? }
        struct Step: Decodable { var from, packet: UInt32; var text, companion: String? }
        struct Case: Decodable { var name: String; var steps: [Step]; var attachedTo: UInt32?; var attachedPackets: [UInt32]? }
        struct Sizes: Decodable { var fits, tooLong: String }
        struct Mismatch: Decodable { var text, companion: String }
        var cases: [Case]
        var sizes: Sizes
        var wrongCompanion: Mismatch
        var report: Original
        var valid: [Valid]
        var chat: [String]
    }

    private var vectors: Vectors!
    private var store: Store!
    private var inbox: Inbox!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "follow-up-vectors", withExtension: "json"))
        vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
    }

    private func bytes(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { i in
            UInt8(hex.dropFirst(i).prefix(2), radix: 16)!
        })
    }

    private func hear(_ text: String, from: UInt32 = node, packet: UInt32, channel: RadioChannel = dsm, at: TimeInterval = 0) throws {
        try hear(Data(text.utf8), port: MeshPacket.Port.text, from: from, packet: packet, channel: channel, at: at)
    }
    private func hear(companion: String, from: UInt32 = node, packet: UInt32) throws {
        try hear(bytes(companion), port: DIA1.port, from: from, packet: packet, channel: dsm, at: 0)
    }
    private func hear(_ payload: Data, port: Int, from: UInt32, packet: UInt32, channel: RadioChannel, at: TimeInterval) throws {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (from, MeshPacket.broadcast, channel.index, packet, port, payload)
        _ = try inbox.receive(heard, channel: channel, now: now.addingTimeInterval(at))
    }
    private func hearReport() throws {
        try hear(vectors.report.text, packet: vectors.report.packet)
        try hear(companion: vectors.report.companion, packet: 900)
    }

    func testSharedExamples() throws {
        for example in vectors.valid {
            let body = DIA1.split(example.text).body
            let read = try XCTUnwrap(FollowUp(body), example.text)
            XCTAssertEqual([read.word.rawValue, read.tag, read.target.text, read.details], [example.word, example.tag, example.reference, example.details])
            XCTAssertEqual(read.text, body)
            XCTAssertNil(ReportParser().parse(example.text), "Never a report, even in builds that don't know follow-ups")
            guard let companion = example.companion else { continue }
            let proof = try XCTUnwrap(DIA1.check(bytes(companion)))
            XCTAssertTrue(DIA1.matches(example.text, proof), example.text)
            XCTAssertNil(proof.point)
            XCTAssertEqual(DIA1.hex(proof.publicKey), example.signer)
            XCTAssertEqual(proof.observedAt.timeIntervalSince1970, example.observed)
            XCTAssertFalse(DIA1.matches(example.text.replacingOccurrences(of: "|", with: "| x"), proof))
        }
        for text in vectors.chat {
            XCTAssertNil(FollowUp(text), text)
            XCTAssertNil(ReportParser().parse(text), text)
        }
    }

    func testSharedCases() throws {
        for example in vectors.cases {
            store = try Store(url: nil)
            inbox = Inbox(store: store, streets: nil)
            for step in example.steps {
                if let text = step.text { try hear(text, from: step.from, packet: step.packet) }
                if let companion = step.companion { try hear(companion: companion, from: step.from, packet: step.packet) }
            }
            let attached = try store.reports().filter { !$0.followUps.isEmpty }
            XCTAssertEqual(attached.map(\.packet), example.attachedTo.map { [$0] } ?? [], example.name)
            if let packets = example.attachedPackets { XCTAssertEqual(attached.flatMap(\.followUps).map(\.key.packet), packets, example.name) }
            XCTAssertTrue(attached.allSatisfy { $0.category == .road }, example.name)
        }
        for (text, fits) in [(vectors.sizes.fits, true), (vectors.sizes.tooLong, false)] {
            let followUp = try XCTUnwrap(FollowUp(text))
            if fits { XCTAssertEqual(try Compose.checkedFollowUp(followUp), text) } else { XCTAssertThrowsError(try Compose.checkedFollowUp(followUp)) }
        }
        let proof = try XCTUnwrap(DIA1.check(bytes(vectors.wrongCompanion.companion)))
        XCTAssertFalse(DIA1.matches(vectors.wrongCompanion.text, proof))
    }

    func testAttachesAndSaysWhoSaidIt() throws {
        try hearReport()
        for (i, example) in vectors.valid.suffix(3).enumerated() {
            try hear(example.text, from: 5, packet: 10 + UInt32(i), at: Double(i))
            try hear(companion: example.companion!, from: 5, packet: 20 + UInt32(i))
        }
        let report = try XCTUnwrap(store.reports().first)
        XCTAssertEqual(try store.reports().count, 1)
        XCTAssertEqual(report.followUps.map(\.followUp.details), vectors.valid.suffix(3).map(\.details))
        XCTAssertEqual(report.followUps.map { report.author(of: $0) },
                       ["Unknown signer · signed the report too", "Unknown signer · not the report's signer", "Unknown signer · not the report's signer"])
        XCTAssertTrue(report.saidEnded)
        XCTAssertNil(report.verdict)
        XCTAssertNil(report.keepUntil)
        XCTAssertEqual(report.coordinate, Coordinate(latitude: 41.6, longitude: -93.625), "Coordinates in an update are only words")
        XCTAssertEqual(SourceCount([report]).total, 1)
    }

    func testWaitsForItsReport() throws {
        try hear(vectors.valid[0].text, from: 5, packet: 10)
        XCTAssertEqual(try store.chat(channel: "DSM").count, 1, "Shown as chat meanwhile")
        XCTAssertTrue(try store.reports().isEmpty)
        try hearReport()
        XCTAssertEqual(try store.reports().first?.followUps.count, 1)
    }

    func testReportWithoutItsSignature() throws {
        try hear(vectors.report.text, packet: vectors.report.packet)
        try hear(vectors.valid[0].text, from: 5, packet: 10)
        XCTAssertEqual(try store.reports().first?.followUps.count, 1, "The signature may be lost, but the ID is in the text")
        try hear(vectors.report.text, from: 6, packet: 44)
        XCTAssertEqual(try store.reports().flatMap(\.followUps).count, 0, "Two unproven claims to one ID: no guessing")
        try hear(companion: vectors.report.companion, packet: 900)
        let reports = try store.reports()
        XCTAssertEqual(reports.first { $0.from == node }?.followUps.count, 1, "The proven one wins")
        XCTAssertEqual(reports.first { $0.from == 6 }?.followUps.count, 0)
    }

    func testOnlyOnItsChannelAndNeverSOS() throws {
        try hear("#ROAD NOLOC | tree", packet: 1)
        try hear("Update ROAD @!da5a1234-00000001 | elsewhere", from: 5, packet: 2, channel: other)
        XCTAssertEqual(try store.reports().first?.followUps.count, 0)
        try hear("#SOS trapped", packet: 3)
        try hear("Ended SOS @!da5a1234-00000003 | all fine", from: 5, packet: 4)
        XCTAssertTrue(try store.reports().allSatisfy(\.followUps.isEmpty))
        XCTAssertFalse(try XCTUnwrap(store.reports().first { $0.category == .sos }).takesFollowUps)
        XCTAssertEqual(try store.chat(channel: "DSM").count, 1)
    }

    func testSentTwiceCountsOnce() throws {
        try hearReport()
        let example = vectors.valid[3]
        for packet: UInt32 in [10, 11] { try hear(example.text, packet: packet) }
        try hear(companion: example.companion!, packet: 12)
        let entries = try XCTUnwrap(store.reports().first).followUps
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.repeats, [ReportKey(from: node, packet: 11)])
    }

    func testReplyToARepeatedCopyFindsTheReport() throws {
        try hearReport()
        try hear(vectors.report.text, packet: 77)
        try hear("Update ROAD @!da5a1234-0000004d | saw it", from: 5, packet: 10)
        let reports = try store.reports()
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.followUps.count, 1)
    }

    func testWritesTheRightReference() throws {
        try hear(vectors.report.text, packet: vectors.report.packet)
        var report = try XCTUnwrap(store.reports().first)
        XCTAssertEqual(FollowUp(.update, on: report, details: "a\nb").text, "Update ROAD @!da5a1234-9f8e7d6c | a b")
        try hear(companion: vectors.report.companion, packet: 900)
        report = try XCTUnwrap(store.reports().first)
        XCTAssertEqual(FollowUp(.ended, on: report, details: "x").target, .report(String(vectors.report.reportID.prefix(16))))
        XCTAssertThrowsError(try Compose.checkedFollowUp(FollowUp(.update, on: report, details: " "))) { XCTAssertEqual($0 as? Compose.Problem, .empty) }
        XCTAssertThrowsError(try Compose.checkedFollowUp(FollowUp(.update, on: report, details: String(repeating: "é", count: 80))))
    }

    func testSendingSignedAfterChatAndRemoving() throws {
        try hearReport()
        let report = try XCTUnwrap(store.reports().first)
        let key = Curve25519.Signing.PrivateKey()
        try store.rememberMyKey(key.publicKey.rawRepresentation)
        let outbox = Outbox(store: store)
        let text = try Compose.checkedFollowUp(FollowUp(.ended, on: report, details: "clear"), limit: Compose.maxBytes - DIA1.suffixBytes)
        let id = try outbox.add(try DIA1.sign(text, key: key), as: .followUp, channel: dsm, packet: 500, now: now)
        try outbox.add(.chat, "hello", channel: dsm, packet: 501, now: now)
        XCTAssertEqual(try outbox.next(channels: [dsm], now: now)?.item.kind, .chat)
        try outbox.finish(packet: 501, .sent)
        for item in try store.outgoing() where item.kind == .chat { try store.remove(item) }
        for step in [OutgoingKind.followUp, .companion] {
            let next = try XCTUnwrap(outbox.next(channels: [dsm], now: now)?.item)
            XCTAssertEqual(next.kind, step)
            try outbox.begin(next, from: 9, now: now)
            let done = try XCTUnwrap(outbox.finish(packet: next.packet, .sent))
            if step == .companion { try inbox.keepSignature(done, from: 9) } else { try inbox.keep(done, from: 9) }
        }
        let entry = try XCTUnwrap(store.reports().first?.followUps.first)
        XCTAssertEqual(entry.delivery, .sent)
        XCTAssertEqual(entry.signer, .me)
        XCTAssertEqual(report.author(of: entry), "You")
        XCTAssertNotNil(id)
    }

    func testRefusedOneCanBeDeletedWhole() throws {
        try hearReport()
        let report = try XCTUnwrap(store.reports().first)
        let outbox = Outbox(store: store)
        try outbox.add(.followUp, FollowUp(.update, on: report, details: "x").text, channel: dsm, packet: 500, now: now)
        try outbox.begin(try XCTUnwrap(store.outgoing().first), from: 9, now: now)
        try inbox.keep(try XCTUnwrap(outbox.finish(packet: 500, .sent)), from: 9)
        XCTAssertEqual(try store.reports().first?.followUps.count, 1)
        var status = ProtoWriter()
        status.varint(1, 9)
        status.varint(4, 500)
        var message = ProtoWriter()
        message.bytes(11, status.data)
        guard case .queueStatus(let answer) = try FromRadio(message.data) else { return XCTFail() }
        try outbox.answered(answer)
        try store.remove(try XCTUnwrap(store.outgoing().first))
        XCTAssertEqual(try store.reports().first?.followUps.count, 0)
    }

    func testBuild7KeptThemAsChat() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        store = try Store(url: url)
        inbox = Inbox(store: store, streets: nil)
        try hearReport()
        try hear(vectors.valid[0].text, from: 5, packet: 10)
        try hear("Update on the weekend: free!", from: 5, packet: 11)
        inbox = nil
        store = nil
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE followups; ALTER TABLE messages DROP COLUMN from_file; ALTER TABLE signatures DROP COLUMN frame; DROP TABLE relays; DROP TABLE relay_parts; DROP TABLE coverage; ALTER TABLE notes DROP COLUMN uid; ALTER TABLE lines DROP COLUMN uid; DROP TABLE sync; DROP TABLE checks; DROP TABLE layers; DROP TABLE my_layers; DROP TABLE roles; DROP TABLE organizers; PRAGMA user_version = 7;", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        store = try Store(url: url)
        XCTAssertEqual(try store.reports().first?.followUps.map(\.followUp.details), [vectors.valid[0].details])
        XCTAssertEqual(try store.shareable(channel: "DSM", since: .distantPast).compactMap(\.companion), [bytes(vectors.report.companion)],
                       "Signatures build 7 matched can still be handed on")
    }
}
