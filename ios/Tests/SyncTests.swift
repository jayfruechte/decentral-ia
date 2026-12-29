import CryptoKit
import SQLite3
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_798_200_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let tree = "#ROAD 41.60000,-93.62500 | Tree down"

/// Stands in for the desktop station, following the same rules.
private final class FakeDesktop: SyncPeer {
    struct Item { var id: Int64; var keys: [String]; var text: String; var review = Sync.Review() }
    var store = "store-a"
    var counter = 0
    var items: [Item] = []
    var marks: [Sync.Mark] = []
    var loseReply = false
    var staleTimes = 0
    var skip: (reviews: Set<Int64>, marks: Set<String>) = ([], [])
    var last: Sync.Changes?
    /// Something the owner does on the phone while the desktop is busy.
    var meanwhile: (() -> Void)?

    func state() async throws -> Sync.DesktopState {
        .init(store: store, counter: counter, hash: "h\(counter)", reports: items.map {
            .init(id: $0.id, keys: $0.keys, text: Sync.hash($0.text), verdict: $0.review.verdict, note: $0.review.note,
                  moved: $0.review.moved, keep: $0.review.keep)
        }, marks: marks)
    }

    func apply(_ changes: Sync.Changes) async throws -> Sync.Applied? {
        if staleTimes > 0 { staleTimes -= 1; return nil }
        last = changes
        for new in changes.reviews where !skip.reviews.contains(new.id) {
            items[items.firstIndex { $0.id == new.id }!].review = new.review
        }
        for mark in changes.put where !skip.marks.contains(mark.uid) {
            if let i = marks.firstIndex(where: { $0.uid == mark.uid }) { marks[i] = mark } else { marks.append(mark) }
        }
        marks.removeAll { changes.delete.contains($0.uid) }
        counter += 1
        meanwhile?()
        meanwhile = nil
        if loseReply { loseReply = false; throw SyncFailure.noAnswer }
        return .init(counter: counter, reviews: skip.reviews.intersection(changes.reviews.map(\.id)),
                     marks: skip.marks.intersection(changes.put.map(\.uid)))
    }
}

@MainActor
final class SyncTests: XCTestCase {
    private var store: Store!
    private var desktop: FakeDesktop!

    override func setUp() async throws {
        store = try Store(url: nil)
        desktop = FakeDesktop()
    }

    private func hear(_ text: String, packet: UInt32, from: UInt32 = 7) throws {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) =
            (from, MeshPacket.broadcast, 1, packet, MeshPacket.Port.text, Data(text.utf8))
        _ = try Inbox(store: store, streets: nil).receive(heard, channel: dsm, now: now)
    }
    /// Both devices hear one report.
    private func both(_ text: String = tree, packet: UInt32 = 1) throws {
        try hear(text, packet: packet)
        desktop.items.append(.init(id: Int64(packet) + 40, keys: ["7/\(packet)"], text: text))
    }
    private func report(_ packet: UInt32 = 1) throws -> Report { try XCTUnwrap(store.reports().first { $0.packet == packet }) }
    @discardableResult private func sync(_ choices: [Sync.Conflict: Sync.Side] = [:]) async throws -> Sync.Outcome {
        try await Sync.run(store: store, peer: desktop, choices: choices)
    }
    /// Syncing again finds nothing to do.
    private func settled(file: StaticString = #filePath, line: UInt = #line) async throws {
        let again = try await sync()
        XCTAssertEqual([again.toPhone, again.toDesktop, again.conflicts.count], [0, 0, 0], file: file, line: line)
        XCTAssertEqual(titles, desktop.marks.map(\.title).sorted(), file: file, line: line)
        XCTAssertEqual(Set(try store.syncState().marks.map(\.uid)), Set(desktop.marks.map(\.uid)), file: file, line: line)
    }
    private var titles: [String] { ((try? store.syncState().marks) ?? []).map(\.title).sorted() }
    private func mark(_ title: String, uid: String = Sync.newUID()) -> Sync.Mark {
        .init(uid: uid, kind: "note", title: title, points: [[41_600_000, -93_625_000]])
    }
    private func addNote(_ text: String) throws { try store.save(MapNote(place: Sync.place([41_600_000, -93_625_000]), text: text)) }
    private func edit(_ text: String, to new: String) throws {
        var note = try XCTUnwrap(store.notes().first { $0.text == text })
        note.text = new
        try store.save(note)
    }

    // MARK: Reviews

    func testReviewsGoBothWays() async throws {
        try both()
        try both("#FIRE 41.60000,-93.62500 | Smoke", packet: 2)
        try store.decide(report(1), .verified, note: "Saw it")
        try store.pin(report(1), at: Sync.place([41_610_000, -93_630_000]))
        try store.keep(report(1), until: .distantFuture)
        desktop.items[1].review = .init(verdict: "accepted", note: "Heard twice", moved: [41_620_000, -93_640_000], keep: 1_800_000_000)
        let outcome = try await sync()
        XCTAssertEqual([outcome.toPhone, outcome.toDesktop], [1, 1])
        XCTAssertEqual(desktop.items[0].review, .init(verdict: "verified", note: "Saw it", moved: [41_610_000, -93_630_000], keep: 0))
        let fire = try report(2)
        XCTAssertEqual(fire.verdict, .accepted)
        XCTAssertEqual(fire.note, "Heard twice")
        XCTAssertEqual(fire.movedTo, Sync.place([41_620_000, -93_640_000]))
        XCTAssertEqual(fire.keepUntil, Date(timeIntervalSince1970: 1_800_000_000))
        try await settled()
        // Taking a decision back is a change like any other.
        try store.decide(report(2), nil)
        desktop.items[0].review.keep = nil
        try await sync()
        XCTAssertNil(desktop.items[1].review.verdict)
        XCTAssertNil(try report(1).keepUntil)
        XCTAssertEqual(try report(1).verdict, .verified)
        try await settled()
    }

    func testDifferentPartsCombineAndTheSamePartAsks() async throws {
        try both()
        try store.decide(report(), .accepted, note: "Mine")
        try store.keep(report(), until: .distantFuture)
        desktop.items[0].review = .init(verdict: "declined", moved: [41_610_000, -93_630_000])
        let outcome = try await sync()
        let conflict = try XCTUnwrap(outcome.conflicts.first)
        XCTAssertEqual(outcome.conflicts.count, 1)
        XCTAssertEqual(conflict.part, .decision)
        // Both keep their own decision; the rest went across.
        XCTAssertEqual(try report().verdict, .accepted)
        XCTAssertEqual(try report().movedTo, Sync.place([41_610_000, -93_630_000]))
        XCTAssertEqual(desktop.items[0].review, .init(verdict: "declined", moved: [41_610_000, -93_630_000], keep: 0))
        let again = try await sync()
        XCTAssertEqual(again.conflicts, [conflict], "it keeps asking")
        // A choice made about something else doesn't count.
        desktop.items[0].review.verdict = "verified"
        let changed = try await sync([conflict: .phone])
        XCTAssertEqual(changed.conflicts.count, 1)
        XCTAssertEqual(desktop.items[0].review.verdict, "verified")
        try await sync([changed.conflicts[0]: .phone])
        XCTAssertEqual(desktop.items[0].review.verdict, "accepted")
        XCTAssertEqual(desktop.items[0].review.note, "Mine")
        try await settled()
        try store.decide(report(), .declined)
        desktop.items[0].review.take(.decision, from: .init(verdict: "verified"))
        let third = try await sync()
        try await sync([third.conflicts[0]: .desktop])
        XCTAssertEqual(try report().verdict, .verified)
        try await settled()
    }

    func testReviewsWaitForReportsTheOtherLacks() async throws {
        try hear(tree, packet: 1)
        try store.decide(report(), .accepted)
        desktop.items = [.init(id: 1, keys: ["7/1"], text: "other words", review: .init(verdict: "declined")),
                         .init(id: 2, keys: ["7/9"], text: tree, review: .init(verdict: "declined"))]
        let outcome = try await sync()
        XCTAssertEqual([outcome.waitingHere, outcome.waitingThere, outcome.toPhone, outcome.toDesktop], [1, 2, 0, 0])
        desktop.items.append(.init(id: 3, keys: ["9/9", "7/1"], text: tree))
        try await sync()
        XCTAssertEqual(desktop.items[2].review.verdict, "accepted")
    }

    func testDistressMessagesStayOut() async throws {
        try hear("#SOS 41.60000,-93.62500 | Help", packet: 1)
        try store.decide(report(), .accepted)
        XCTAssertTrue(try store.syncState().items.isEmpty)
        let outcome = try await sync()
        XCTAssertEqual(outcome.waitingHere, 0)
    }

    func testSkippedReviewIsKeptAndTriedAgain() async throws {
        try both()
        try store.decide(report(), .accepted, note: "A")
        desktop.skip.reviews = [41]
        let outcome = try await sync()
        XCTAssertEqual(outcome.skipped.count, 1)
        XCTAssertEqual(outcome.toDesktop, 0)
        XCTAssertEqual(try report().verdict, .accepted)
        desktop.skip.reviews = []
        try await sync()
        XCTAssertEqual(desktop.items[0].review.verdict, "accepted")
    }

    // MARK: Notes and lines

    func testFirstSyncCombines() async throws {
        try addNote("Same")
        try addNote("Same")
        try addNote("Phone")
        try store.save(MapLine(name: "Path", points: [[41_600_000, -93_625_000], [41_610_000, -93_620_000]].map(Sync.place)))
        desktop.marks = [mark("Same"), mark("Desktop")]
        try await sync()
        XCTAssertEqual(titles, ["Desktop", "Path", "Phone", "Same", "Same"])
        XCTAssertEqual(try store.lines().first?.points.count, 2)
        try await settled()
    }

    func testDeletingAndEditing() async throws {
        for title in ["A", "B", "C", "D", "E", "F"] { try addNote(title) }
        try await sync()
        func there(_ title: String) -> Int { desktop.marks.firstIndex { $0.title == title }! }
        func deleteHere(_ title: String) throws { try store.delete(XCTUnwrap(store.notes().first { $0.text == title })) }
        try deleteHere("A")
        desktop.marks.remove(at: there("B"))
        try deleteHere("C") // but edited there
        desktop.marks[there("C")].title = "C2"
        try edit("D", to: "D2") // but deleted there
        desktop.marks.remove(at: there("D"))
        try edit("E", to: "E phone")
        desktop.marks[there("E")].title = "E desktop"
        desktop.marks[there("F")].title = "F2"
        let kept = desktop.marks[there("E desktop")].uid
        try await sync()
        XCTAssertEqual(titles, ["C2", "D2", "E desktop", "E phone", "F2"])
        XCTAssertEqual(desktop.marks.first { $0.title == "E desktop" }?.uid, kept)
        try await settled()
    }

    func testAnotherDatabaseOrAnOlderOneDeletesNothing() async throws {
        try both()
        try addNote("Phone")
        try store.decide(report(), .accepted)
        desktop.marks = [mark("Desktop")]
        try await sync()
        let (oldCounter, oldMarks) = (desktop.counter, desktop.marks)
        // Another workspace, with nothing in it.
        desktop.store = "store-b"
        desktop.marks = []
        desktop.items[0].review = .init()
        try await sync()
        XCTAssertEqual(titles, ["Desktop", "Phone"])
        XCTAssertEqual(desktop.marks.count, 2)
        XCTAssertEqual(try report().verdict, .accepted)
        XCTAssertEqual(desktop.items[0].review.verdict, "accepted")
        try await settled()
        // The first one again, from before.
        (desktop.store, desktop.counter, desktop.marks) = ("store-a", oldCounter - 1, Array(oldMarks.prefix(1)))
        try await sync()
        XCTAssertEqual(titles, ["Desktop", "Phone"])
        try await settled()
    }

    func testLostReplyLosesNothing() async throws {
        try addNote("One")
        try await sync()
        try addNote("Two")
        try edit("One", to: "One phone")
        desktop.marks.append(mark("Three"))
        desktop.loseReply = true
        do { try await sync(); XCTFail("the reply was lost") } catch { XCTAssertEqual(error as? SyncFailure, .noAnswer) }
        XCTAssertEqual(titles, ["One phone", "Two"], "nothing saved here yet")
        try edit("Two", to: "Two again")
        try await sync()
        XCTAssertEqual(titles, ["One phone", "Three", "Two", "Two again"], "it can't tell which is newer, so both stay")
        try await settled()
    }

    func testEditedOnBothThenALostReplyMakesNoThirdCopy() async throws { try await loseReplyAfterBothEdited(copyID: "0") }
    func testEditedOnBothThenALostReplyMakesNoThirdCopyInTheOtherOrder() async throws { try await loseReplyAfterBothEdited(copyID: "f") }

    private func loseReplyAfterBothEdited(copyID: String) async throws {
        try addNote("One")
        try await sync()
        try edit("One", to: "Phone")
        desktop.marks[0].title = "Desktop"
        desktop.loseReply = true
        _ = try? await sync()
        XCTAssertEqual(desktop.marks.count, 2)
        // IDs are random. The leftover copy may sort before or after the note.
        let copy = try XCTUnwrap(desktop.marks.firstIndex { $0.title == "Phone" })
        desktop.marks[copy].uid = String(repeating: copyID, count: 32)
        try await sync()
        XCTAssertEqual(titles, ["Desktop", "Phone"])
        XCTAssertEqual(desktop.marks.count, 2)
        try await settled()
    }

    func testStaleAndChangesMeanwhile() async throws {
        try addNote("One")
        desktop.staleTimes = 2
        try await sync()
        XCTAssertEqual(desktop.counter, 1)
        desktop.marks.append(mark("Two"))
        desktop.meanwhile = { [self] in try? addNote("Three") }
        try await sync()
        XCTAssertEqual(titles, ["One", "Three", "Two"])
        try await settled()
        desktop.staleTimes = 9
        do { try await sync(); XCTFail("it can't go on forever") } catch { XCTAssertEqual(error as? SyncFailure, .keepsChanging) }
    }

    func testSkippedAndUnusableMarksAreLeftAlone() async throws {
        try addNote("Too long")
        let uid = try store.syncState().marks[0].uid
        desktop.skip.marks = [uid]
        var odd = mark("Odd")
        odd.points = []
        desktop.marks = [odd]
        for _ in 0..<2 {
            let outcome = try await sync()
            XCTAssertEqual(outcome.skipped, ["Odd", "Too long"])
            XCTAssertEqual(titles, ["Too long"])
            XCTAssertEqual(desktop.marks, [odd])
        }
    }

    func testRenamingKeepsEveryDigit() async throws {
        let exact = Coordinate(latitude: 41.600000123456, longitude: -93.625000123456)
        try store.save(MapNote(place: exact, text: "One"))
        try await sync()
        desktop.marks[0].title = "Renamed"
        try await sync()
        XCTAssertEqual(try store.notes().map(\.text), ["Renamed"])
        XCTAssertEqual(try store.notes()[0].place, exact)
    }

    func testRepeatedIDsAreRefused() async throws {
        desktop.marks = [mark("A", uid: String(repeating: "a", count: 32)), mark("B", uid: String(repeating: "a", count: 32))]
        do { try await sync(); XCTFail("refused") } catch { XCTAssertEqual(error as? SyncFailure, .unreadable) }
    }

    /// Random edits on both sides, including lost replies. Whatever was last written and not deleted is still somewhere.
    func testRandomEditsNeverLoseAnything() async throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<30 {
            store = try Store(url: nil)
            desktop = FakeDesktop()
            for round in 0..<6 {
                var written: Set<String> = []
                for n in 0..<4 {
                    let title = "\(round).\(n)"
                    switch Int.random(in: 0..<6, using: &random) {
                    case 0: try addNote("p" + title); written.insert("p" + title)
                    case 1: desktop.marks.append(mark("d" + title)); written.insert("d" + title)
                    case 2:
                        if let note = try store.notes().randomElement(), !written.contains(note.text) {
                            try edit(note.text, to: "pe" + title); written.insert("pe" + title)
                        }
                    case 3:
                        if let i = desktop.marks.indices.randomElement(), !written.contains(desktop.marks[i].title) {
                            desktop.marks[i].title = "de" + title; written.insert("de" + title)
                        }
                    case 4: if let note = try store.notes().randomElement(), !written.contains(note.text) { try store.delete(note) }
                    default:
                        if let i = desktop.marks.indices.randomElement(), !written.contains(desktop.marks[i].title) { desktop.marks.remove(at: i) }
                    }
                }
                desktop.loseReply = Int.random(in: 0..<4, using: &random) == 0
                _ = try? await sync()
                _ = try await sync()
                XCTAssertTrue(written.isSubset(of: Set(titles)), "\(written) \(titles)")
                try await settled()
            }
        }
    }

    // MARK: Storage

    func testAnOlderDatabaseGainsIDs() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        store = try Store(url: url)
        try addNote("Old")
        try addNote("Older")
        store = nil
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "ALTER TABLE notes DROP COLUMN uid; ALTER TABLE lines DROP COLUMN uid; DROP TABLE sync; DROP TABLE checks; DROP TABLE layers; DROP TABLE my_layers; DROP TABLE roles; DROP TABLE organizers; PRAGMA user_version = 11", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        store = try Store(url: url)
        let first = try store.syncState().marks
        XCTAssertEqual(first.count, 2)
        XCTAssertTrue(first.allSatisfy(\.isUsable))
        store = try Store(url: url)
        XCTAssertEqual(try store.syncState().marks, first)
        XCTAssertNil(try store.syncBase())
    }

    // MARK: Shared examples

    private struct Vectors: Decodable {
        struct Code: Decodable { var text, host, secret: String; var port: UInt16 }
        struct Connection: Decodable {
            var psk, phonePrivate, hello, reply, confirm, lasting: String
            var phoneFrames, desktopFrames: [String]
        }
        struct Text: Decodable { var body, sha256: String }
        struct Degrees: Decodable { var degrees: Double; var millionths: Int }
        var code: Code
        var connections: [String: Connection]
        var text: Text
        var coordinates: [Degrees]
    }

    private func bytes(_ hex: String) -> Data {
        var hex = hex[...], out = Data()
        while !hex.isEmpty { out.append(UInt8(hex.prefix(2), radix: 16)!); hex = hex.dropFirst(2) }
        return out
    }

    func testSharedExamples() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sync-vectors", withExtension: "json"))
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        let pairing = try SyncPairing(code: vectors.code.text + "\n")
        XCTAssertEqual([pairing.host, "\(pairing.port)"], [vectors.code.host, "\(vectors.code.port)"])
        XCTAssertEqual(pairing.key, bytes(vectors.code.secret))
        for (name, c) in vectors.connections {
            let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes(c.phonePrivate)), reply = bytes(c.reply)
            let hello = SyncKeys.hello(bytes(c.psk), isCode: name == "pairing", publicKey: key.publicKey.rawRepresentation)
            XCTAssertEqual(hello, bytes(c.hello), name)
            let keys = try SyncKeys(psk: bytes(c.psk), privateKey: key, hello: hello, desktopKey: reply.prefix(32))
            XCTAssertTrue(keys.isDesktop(reply.suffix(32)), name)
            XCTAssertFalse(keys.isDesktop(Data(count: 32)), name)
            XCTAssertEqual(keys.proof, bytes(c.confirm), name)
            XCTAssertEqual(keys.lasting.withUnsafeBytes { Data($0) }, bytes(c.lasting), name)
            for i in 0..<2 {
                XCTAssertEqual(try SyncKeys.seal(Data(#"{"type":"get"}"#.utf8), keys.toDesktop, count: UInt64(i)), bytes(c.phoneFrames[i]), name)
                let frame = bytes(c.desktopFrames[i])
                XCTAssertEqual(try SyncKeys.open(frame.dropFirst(4), keys.toPhone, count: UInt64(i)), Data(#"{"type":"stale"}"#.utf8), name)
                XCTAssertThrowsError(try SyncKeys.open(frame.dropFirst(4), keys.toPhone, count: UInt64(i + 1)), "replayed")
            }
        }
        XCTAssertEqual(Sync.hash(vectors.text.body), vectors.text.sha256)
        for c in vectors.coordinates { XCTAssertEqual(Sync.micro(c.degrees), c.millionths) }
    }

    func testCodesFromElsewhereAreRefused() {
        let secret = String(repeating: "A", count: 43)
        XCTAssertNoThrow(try SyncPairing(code: "DIS1:10.0.0.4:4404:" + secret))
        for bad in ["DIS1:8.8.8.8:4404:" + secret, "DIS1:172.32.0.1:4404:" + secret, "DIS1:example.com:4404:" + secret,
                    "DIS1:192.168.1.2:0:" + secret, "DIS1:192.168.1.2:4404:" + secret + "A", "DIA1:192.168.1.2:4404:" + secret,
                    "DIS1:192.168.1.2:4404:" + secret + ":x", "DIS1:192.168.1:4404:" + secret, ""] {
            XCTAssertThrowsError(try SyncPairing(code: bad), bad)
        }
    }

    func testChangesAreWrittenAsTheFormatSays() throws {
        let changes = Sync.Changes(hash: "h", reviews: [.init(id: 4, text: "t", review: .init())])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(changes)) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "apply")
        let review = try XCTUnwrap((json["reviews"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(review.keys), ["id", "text", "verdict", "note", "moved", "keep"])
        XCTAssertTrue(review["verdict"] is NSNull)
        let reply = try JSONDecoder().decode(Sync.Applied.self, from: Data(#"{"type":"applied","counter":3,"skipped":[7,"ab"]}"#.utf8))
        XCTAssertEqual(reply.counter, 3)
        XCTAssertEqual(reply.reviews, [7])
        XCTAssertEqual(reply.marks, ["ab"])
    }
}
