import SQLite3
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let open = RadioChannel(index: 0, name: "", isPrimary: true, isPrivate: false)
private let here = Coordinate(latitude: 41.6, longitude: -93.625)

final class ComposeTests: XCTestCase {
    func testText() {
        XCTAssertEqual(Compose.report("fire", description: "garage\non fire", at: here), "#FIRE 41.60000,-93.62500 | garage on fire")
        XCTAssertEqual(Compose.report("power", description: "lines down", at: nil), "#POWER NOLOC | lines down")
        XCTAssertEqual(Compose.report("supplies", description: " ", at: nil), "#SUPPLIES NOLOC")
    }

    func testEveryCategoryReadsBack() throws {
        for category in Compose.categories {
            for place in [here, nil] {
                let text = try Compose.checkedReport(category.rawValue, description: "details here", at: place)
                let parsed = try XCTUnwrap(ReportParser().parse(text), text)
                XCTAssertEqual(parsed.category, category, text)
                XCTAssertEqual(parsed.location, place.map { .coordinate($0) } ?? .withheld, text)
                XCTAssertEqual(parsed.details, "details here", text)
            }
        }
        XCTAssertFalse(Compose.categories.contains(.sos))
    }

    func testLimitIsInBytes() throws {
        let head = Compose.bytes("#FIRE NOLOC | ")
        XCTAssertNoThrow(try Compose.checkedReport("fire", description: String(repeating: "a", count: 165 - head), at: nil))
        XCTAssertThrowsError(try Compose.checkedReport("fire", description: String(repeating: "a", count: 166 - head), at: nil)) {
            XCTAssertEqual($0 as? Compose.Problem, .tooLong(166, 165))
        }
        // 83 two-byte letters: 83 characters, 166 bytes.
        XCTAssertThrowsError(try Compose.checkedChat(String(repeating: "é", count: 83)))
        XCTAssertNoThrow(try Compose.checkedChat(String(repeating: "é", count: 82) + "a"))
    }

    func testChatCannotBeSOSOrAReport() {
        for text in ["#SOS", "#sos help", "#Sos: trapped"] {
            XCTAssertThrowsError(try Compose.checkedChat(text), text) { XCTAssertEqual($0 as? Compose.Problem, .sos, text) }
        }
        XCTAssertThrowsError(try Compose.checkedChat("#fire 41.6000,-93.6250")) {
            XCTAssertEqual($0 as? Compose.Problem, .looksLikeReport)
        }
        XCTAssertEqual(try Compose.checkedChat("  I saw it too \n"), "I saw it too")
        XCTAssertEqual(try Compose.checkedChat("#lunch anyone?"), "#lunch anyone?")
    }

    func testNoLocationMeansNoCoordinates() {
        XCTAssertThrowsError(try Compose.checkedReport("fire", description: "near 41.6000,-93.6250", at: nil))
    }

    func testPacketBytes() throws {
        let data = ToRadio.text("hi", channel: 1, id: 0x01020304, hopLimit: 0)
        var outer = ProtoReader(data)
        let (field, value) = try XCTUnwrap(outer.next())
        XCTAssertEqual(field, 1)
        let packet = try MeshPacket(try XCTUnwrap(value.data))
        XCTAssertEqual(packet.to, MeshPacket.broadcast)
        XCTAssertEqual(packet.channel, 1)
        XCTAssertEqual(packet.id, 0x01020304)
        XCTAssertEqual(packet.text, "hi")
        var inner = ProtoReader(try XCTUnwrap(value.data))
        var hops: UInt32?
        while let (field, value) = try inner.next() { if field == 9 { hops = value.uint32 } }
        XCTAssertEqual(hops, 3, "Without a hop limit nobody passes it on")
    }

    func testRadioAnswers() throws {
        var status = ProtoWriter()
        status.varint(1, 9)
        status.varint(4, 77)
        var message = ProtoWriter()
        message.bytes(11, status.data)
        guard case .queueStatus(let answer) = try FromRadio(message.data) else { return XCTFail() }
        XCTAssertEqual(answer.result, 9)
        XCTAssertEqual(answer.packet, 77)

        var lora = ProtoWriter()
        lora.varint(8, 5)
        var config = ProtoWriter()
        config.bytes(6, lora.data)
        var wrapped = ProtoWriter()
        wrapped.bytes(5, config.data)
        guard case .hopLimit(5) = try FromRadio(wrapped.data) else { return XCTFail() }
    }
}

final class OutboxTests: XCTestCase {
    private var store: Store!
    private var outbox: Outbox!

    override func setUpWithError() throws {
        store = try Store(url: nil)
        outbox = Outbox(store: store)
    }

    private func add(_ text: String, _ kind: OutgoingKind = .chat, packet: UInt32, at date: Date = now) throws {
        try outbox.add(kind, text, channel: dsm, packet: packet, now: date)
    }
    private func item(_ packet: UInt32) throws -> Outgoing { try XCTUnwrap(store.outgoing().first { $0.packet == packet }) }
    private func next(_ date: Date = now, channels: [RadioChannel] = [dsm]) throws -> UInt32? {
        try outbox.next(channels: channels, now: date)?.item.packet
    }
    private func send(_ packet: UInt32, at date: Date, result: OutgoingState = .sent) throws {
        try outbox.begin(try item(packet), from: 1, now: date)
        try outbox.finish(packet: packet, result)
    }

    func testReportsGoBeforeChat() throws {
        try add("hello", packet: 1)
        try add("#FIRE NOLOC | x", .report, packet: 2)
        try add("again", packet: 3)
        XCTAssertEqual(try next(), 2)
        try send(2, at: now)
        XCTAssertEqual(try next(), 1)
    }

    func testTenSecondsApartAndSixAMinute() throws {
        XCTAssertEqual(try outbox.allowedAt(now: now), now)
        for i in 0..<6 {
            let at = now.addingTimeInterval(Double(i) * 10)
            try add("m\(i)", packet: UInt32(i + 1), at: at)
            XCTAssertEqual(try outbox.allowedAt(now: at), at)
            try send(UInt32(i + 1), at: at)
            XCTAssertEqual(try outbox.allowedAt(now: at.addingTimeInterval(1)), i < 5 ? at.addingTimeInterval(10) : now.addingTimeInterval(60))
        }
        // A new queue on the same database still counts them.
        XCTAssertEqual(try Outbox(store: store).allowedAt(now: now.addingTimeInterval(55)), now.addingTimeInterval(60))
    }

    func testRetriesCountAgainstTheLimitAndKeepTheirID() throws {
        try add("x", packet: 42)
        try send(42, at: now, result: .failed)
        XCTAssertNil(try next(), "A refused message isn't retried by itself")
        try outbox.retry(try item(42).id, channels: [dsm], now: now.addingTimeInterval(1))
        XCTAssertEqual(try next(now.addingTimeInterval(1)), 42)
        XCTAssertEqual(try outbox.allowedAt(now: now.addingTimeInterval(1)), now.addingTimeInterval(10))
    }

    func testClockSetBackDoesNotBlockSending() throws {
        try add("x", packet: 1)
        try send(1, at: now)
        let back = now.addingTimeInterval(-3600)
        XCTAssertEqual(try outbox.allowedAt(now: back), back.addingTimeInterval(10))
        XCTAssertEqual(try outbox.allowedAt(now: back.addingTimeInterval(11)), back.addingTimeInterval(11))
    }

    func testOnlyUnsentCanBeDeletedAndUncertainCanBeDismissed() throws {
        try add("x", packet: 1)
        let shown = try item(1) // still says waiting after it has gone
        try send(1, at: now)
        try store.remove(shown)
        XCTAssertEqual(try item(1).state, .sent)
        try add("y", packet: 2)
        try send(2, at: now.addingTimeInterval(10), result: .uncertain)
        try store.remove(try item(2))
        XCTAssertEqual(try store.outgoing().count, 2)
        try outbox.dismiss(try item(2).id)
        XCTAssertEqual(try item(2).state, .dismissed)
        XCTAssertFalse(try item(2).isStale(at: now.addingTimeInterval(2000)))
    }

    func testOnlyAGoodFixGettingOldIsRefreshed() {
        XCTAssertTrue(LocationProvider.isAgeing(seconds: 45, uncertainty: 10))
        XCTAssertFalse(LocationProvider.isAgeing(seconds: 5, uncertainty: 10))
        XCTAssertFalse(LocationProvider.isAgeing(seconds: 45, uncertainty: 500))
        XCTAssertFalse(LocationProvider.isAgeing(seconds: 45, uncertainty: -1))
    }

    func testOldMessagesWaitForThePersonWithoutBlockingOthers() throws {
        try add("old", .report, packet: 1)
        let later = now.addingTimeInterval(901)
        try add("new", packet: 2, at: later)
        XCTAssertTrue(try item(1).isStale(at: later))
        XCTAssertEqual(Outbox.hold(try item(1), channels: [dsm], now: later), "More than 15 minutes old")
        XCTAssertEqual(try next(later), 2)
        try outbox.retry(try item(1).id, channels: [dsm], now: later)
        XCTAssertEqual(try next(later), 1)
        XCTAssertEqual(try item(1).createdAt, now, "The original time is kept")
    }

    func testInterruptedSendIsUncertainAndNotResent() throws {
        try add("x", packet: 1)
        try outbox.begin(try item(1), from: 1, now: now)
        try Outbox(store: store).recover()
        XCTAssertEqual(try item(1).state, .uncertain)
        XCTAssertNil(try next())
    }

    func testRadioAnswerCanRefuseBeforeOrAfterHandover() throws {
        var refusal = ProtoWriter()
        refusal.varint(1, 9)
        refusal.varint(4, 1)
        let status = try QueueStatus(refusal.data)
        try add("x", packet: 1)
        try outbox.begin(try item(1), from: 1, now: now)
        try outbox.answered(status)
        try outbox.finish(packet: 1, .sent)
        XCTAssertEqual(try item(1).state, .failed)
    }

    func testPublicChannelsNeedAYes() throws {
        XCTAssertThrowsError(try outbox.add(.chat, "x", channel: open, packet: 1, now: now)) {
            XCTAssertTrue($0 is Outbox.NeedsPublicConfirmation)
        }
        XCTAssertTrue(try store.outgoing().isEmpty)
        try outbox.add(.chat, "x", channel: open, publicConfirmed: true, packet: 1, now: now)
        XCTAssertEqual(try next(channels: [open]), 1)
    }

    func testAChannelThatTurnedPublicOrVanishedIsHeld() throws {
        try add("x", packet: 1)
        var nowPublic = dsm
        nowPublic.isPrivate = false
        XCTAssertNil(try next(channels: [nowPublic]))
        XCTAssertNil(try next(channels: [open]))
        XCTAssertThrowsError(try outbox.retry(try item(1).id, channels: [nowPublic], now: now))
        try outbox.retry(try item(1).id, channels: [nowPublic], publicConfirmed: true, now: now)
        XCTAssertEqual(try next(channels: [nowPublic]), 1)
    }
}

final class ReviewTests: XCTestCase {
    private var store: Store!
    private var inbox: Inbox!

    override func setUpWithError() throws {
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
    }

    private func hear(_ text: String, id: UInt32) throws {
        guard case .packet(let packet) = try FromRadio(Sample.text(text, from: 7, id: id, at: UInt32(now.timeIntervalSince1970))) else {
            return XCTFail()
        }
        _ = try inbox.receive(packet, channel: dsm, now: now)
    }
    private func only() throws -> Report { try XCTUnwrap(store.reports().first) }

    func testDecisionsStayApartFromTheMessage() throws {
        try hear("#FIRE somewhere", id: 1)
        let original = try only()
        try store.decide(original, .verified, note: "saw it")
        try store.pin(original, at: here)
        var report = try only()
        XCTAssertEqual(report.verdict, .verified)
        XCTAssertEqual(report.note, "saw it")
        XCTAssertEqual(report.coordinate, here)
        XCTAssertNil(report.receivedCoordinate)
        XCTAssertEqual(report.text, original.text)
        XCTAssertEqual(report.source, .unsigned)
        try store.pin(report, at: nil)
        report = try only()
        XCTAssertNil(report.coordinate)
        XCTAssertEqual(report.verdict, .verified)
    }

    func testARepeatStaysDeclinedUntilRestored() throws {
        try hear("#FIRE 41.6000,-93.6250", id: 1)
        try store.decide(try only(), .declined)
        try hear("#FIRE 41.6000,-93.6250", id: 1)
        XCTAssertEqual(try store.reports().map(\.isDeclined), [true])
        // A second transmission is a separate observation.
        try hear("#FIRE 41.6000,-93.6250", id: 2)
        XCTAssertEqual(try store.reports().filter { !$0.isDeclined }.count, 1)
        try store.decide(try XCTUnwrap(store.reports().first(where: \.isDeclined)), nil)
        XCTAssertFalse(try store.reports().contains(where: \.isDeclined))
    }

    func testOwnReportsAreKeptAndChatIsSeparate() throws {
        let outbox = Outbox(store: store)
        try outbox.add(.report, "#FIRE NOLOC | x", channel: dsm, packet: 5, now: now)
        try outbox.begin(try store.outgoing()[0], from: 1, now: now)
        let item = try XCTUnwrap(outbox.finish(packet: 5, .sent))
        try inbox.keep(item, from: 1)
        try inbox.keep(item, from: 1)
        XCTAssertEqual(try store.reports().count, 1)
        XCTAssertEqual(try only().delivery, .sent)
        try hear("I saw it too", id: 9)
        XCTAssertEqual(try store.chat(channel: "DSM").map(\.text), ["I saw it too"])
    }

    /// The database build 1 left on a phone, written out as it was.
    func testDatabaseFromBuild1KeepsItsReports() throws {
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
            INSERT INTO messages VALUES(7, 1, 'DSM', '#FIRE 41.6,-93.625 | old', 1800000000, 0);
            INSERT INTO reports(from_node, packet, tag, details, said_here, latitude, longitude) VALUES(7, 1, 'FIRE', 'old', 0, 41.6, -93.625);
            INSERT INTO nodes VALUES(7, 'Neighbor', 'N');
            PRAGMA user_version = 1;
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        for _ in 1...2 { // opening again must not migrate twice
            let upgraded = try Store(url: url)
            let report = try XCTUnwrap(upgraded.reports().first)
            XCTAssertEqual(report.details, "old")
            XCTAssertEqual(report.senderName, "Neighbor")
            XCTAssertEqual(report.coordinate, here)
            try upgraded.decide(report, .verified)
            XCTAssertEqual(try upgraded.reports().first?.verdict, .verified)
        }
    }
}

final class NoteTests: XCTestCase {
    func testAddEditDelete() throws {
        let store = try Store(url: nil)
        try store.save(MapNote(place: here, text: "gate"))
        var note = try XCTUnwrap(store.notes().first)
        note.text = "locked gate"
        try store.save(note)
        XCTAssertEqual(try store.notes(), [note])
        try store.delete(note)
        XCTAssertTrue(try store.notes().isEmpty)
        XCTAssertTrue(try store.outgoing().isEmpty)
    }
}

final class FilterTests: XCTestCase {
    private func report(_ tag: String, hoursAgo: Double = 0, signer: Signer? = nil) -> Report {
        Report(from: 1, packet: 1, tag: tag, details: "", text: "", observedAt: now.addingTimeInterval(-hoursAgo * 3600),
               source: .unsigned, placement: .needsReview(""), saidHere: false, signerKey: signer == nil ? nil : Data([1]),
               signer: signer)
    }

    func testCategoryAndSigned() {
        var filter = ReportFilter()
        XCTAssertFalse(filter.isOn)
        filter.hidden = ["road"]
        XCTAssertFalse(filter.shows(report("ROAD")))
        filter.signedOnly = true
        for signer in [nil, .unknown, .revoked("x")] as [Signer?] {
            XCTAssertFalse(filter.shows(report("FIRE", signer: signer)))
        }
        for signer in [.me, .contact("x")] as [Signer] { XCTAssertTrue(filter.shows(report("FIRE", signer: signer))) }
    }

    func testDistressIsNeverHidden() {
        let filter = ReportFilter(hidden: Set(Category.allCases.map(\.rawValue)), signedOnly: true, hiddenChannels: [""])
        XCTAssertTrue(filter.shows(report("SOS", hoursAgo: 500)))
    }

    func testChatLocationOnlyWhenAsked() throws {
        XCTAssertEqual(try Compose.checkedChat("all fine"), "all fine")
        XCTAssertEqual(try Compose.checkedChat("all fine", at: here), "all fine @ 41.60000,-93.62500")
        XCTAssertThrowsError(try Compose.checkedChat(String(repeating: "a", count: 160), at: here))
        XCTAssertThrowsError(try Compose.checkedChat("#lunch", at: here))
    }

    func testFullRadioQueue() throws {
        var full = ProtoWriter()
        full.varint(3, 16)
        XCTAssertTrue(try QueueStatus(full.data).isFull)
        full.varint(2, 4)
        XCTAssertFalse(try QueueStatus(full.data).isFull)
        XCTAssertFalse(try QueueStatus(Data()).isFull)
    }

    func testLooserHereLimits() throws {
        let store = try Store(url: nil)
        let inbox = Inbox(store: store, streets: nil)
        inbox.limits = HereLimits(seconds: 300, meters: 100)
        let t = UInt32(now.timeIntervalSince1970)
        for data in [Sample.position(7, 41.6, -93.625, at: t - 200), Sample.text("#FIRE HERE", from: 7, id: 1, at: t)] {
            guard case .packet(let packet) = try FromRadio(data) else { return XCTFail() }
            _ = try inbox.receive(packet, channel: dsm, now: now)
        }
        XCTAssertEqual(try store.reports().first?.coordinate, here)
    }
}

final class HardeningTests: XCTestCase {
    func testBusyHoldRunsOut() throws {
        var full = ProtoWriter()
        full.varint(3, 16)
        var hold = BusyHold()
        XCTAssertNil(hold.remaining(at: now))
        hold.note(try QueueStatus(full.data), at: now)
        XCTAssertEqual(hold.remaining(at: now.addingTimeInterval(10)), 20)
        XCTAssertNil(hold.remaining(at: now.addingTimeInterval(30)))
        hold.note(try QueueStatus(full.data), at: now)
        full.varint(2, 3)
        hold.note(try QueueStatus(full.data), at: now)
        XCTAssertNil(hold.remaining(at: now))
    }

    func testThousandsOfMessages() throws {
        let store = try Store(url: nil)
        let inbox = Inbox(store: store, streets: nil)
        let start = UInt32(now.timeIntervalSince1970)
        func receive(_ i: Int) throws {
            let text = i % 3 == 0 ? "just chatting \(i)" : "#ROAD 41.6,-93.625 closed \(i)"
            let data = Sample.text(text, from: UInt32(1 + i % 20), id: UInt32(i + 1), at: start)
            guard case .packet(let packet) = try FromRadio(data) else { return XCTFail() }
            _ = try inbox.receive(packet, channel: dsm, now: now)
        }
        for i in 0..<3000 { try receive(i) }
        for i in 0..<300 { try receive(i) }   // the same packets again
        let began = Date()
        let reports = try store.reports()
        let took = Date().timeIntervalSince(began)
        print("Loaded \(reports.count) reports in \(took) s")
        XCTAssertEqual(reports.count, 2000)
        XCTAssertLessThan(took, 0.5)
    }
}

final class FindingTests: XCTestCase {
    private func report(_ tag: String, _ details: String, at place: Coordinate?) -> Report {
        Report(from: 1, packet: 1, tag: tag, details: details, text: "#\(tag) \(details)", observedAt: now, source: .unsigned,
               placement: place.map { .placed($0) } ?? .needsReview(""), saidHere: false)
    }

    func testSearchWantsEveryWord() {
        let fire = report("FIRE", "garage on Ingersoll", at: here)
        XCTAssertTrue(fire.matches(""))
        XCTAssertTrue(fire.matches("fire ingersoll"))
        XCTAssertFalse(fire.matches("fire bridge"))
    }

    func testDistanceKeepsDistressAndUnplaced() {
        let far = Coordinate(latitude: here.latitude + 0.1, longitude: here.longitude)
        let filter = ReportFilter(miles: 2, center: here)
        XCTAssertTrue(filter.shows(report("ROAD", "", at: here)))
        XCTAssertFalse(filter.shows(report("ROAD", "", at: far)))
        XCTAssertTrue(filter.shows(report("SOS", "", at: far)))
        XCTAssertTrue(filter.shows(report("ROAD", "", at: nil)))
        XCTAssertTrue(ReportFilter(miles: 2).shows(report("ROAD", "", at: far)))
    }

    func testDistanceIsSaved() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "finding"))
        defer { defaults.removePersistentDomain(forName: "finding") }
        ReportFilter(miles: 5, center: here).save(defaults)
        XCTAssertEqual(ReportFilter.load(defaults), ReportFilter(miles: 5, center: here))
    }
}

final class LineTests: XCTestCase {
    func testLengthAndStorage() throws {
        let north = Coordinate(latitude: here.latitude + 0.0144927, longitude: here.longitude)
        XCTAssertEqual(MapLine.miles([here, north]), 1, accuracy: 0.01)
        XCTAssertEqual(MapLine.miles([here]), 0)
        let store = try Store(url: nil)
        try store.save(MapLine(name: "walk", points: [here, north]))
        let line = try XCTUnwrap(store.lines().first)
        XCTAssertEqual(line.points, [here, north])
        try store.delete(line)
        XCTAssertTrue(try store.lines().isEmpty)
        XCTAssertTrue(try store.outgoing().isEmpty)
    }
}

final class PaceTests: XCTestCase {
    func testSaysWhyItIsWaiting() throws {
        let store = try Store(url: nil)
        let outbox = Outbox(store: store)
        XCTAssertNil(try outbox.pace(now: now))
        try store.noteAttempt(at: now.addingTimeInterval(-2))
        XCTAssertEqual(try outbox.pace(now: now), "Waiting its turn: one message every 10 seconds")
        XCTAssertNil(try outbox.pace(now: now.addingTimeInterval(20)))
    }
}

final class LifetimeTests: XCTestCase {
    private func report(_ tag: String, hoursAgo: Double, keepUntil: Date? = nil) -> Report {
        Report(from: 1, packet: 1, tag: tag, details: "", text: "", observedAt: now.addingTimeInterval(-hoursAgo * 3600),
               source: .unsigned, placement: .placed(here), saidHere: false, keepUntil: keepUntil)
    }

    func testNothingExpiresUnlessAsked() {
        XCTAssertFalse(Lifetimes().isExpired(report("FIRE", hoursAgo: 10_000), at: now))
    }

    func testOneReportBeatsItsCategoryWhichBeatsTheRest() {
        let times = Lifetimes(hours: 6, byCategory: ["road": 24, "shelter": 0])
        XCTAssertFalse(times.isExpired(report("FIRE", hoursAgo: 5), at: now))
        XCTAssertTrue(times.isExpired(report("FIRE", hoursAgo: 7), at: now))
        XCTAssertFalse(times.isExpired(report("ROAD", hoursAgo: 7), at: now))
        XCTAssertTrue(times.isExpired(report("ROAD", hoursAgo: 25), at: now))
        XCTAssertFalse(times.isExpired(report("SHELTER", hoursAgo: 1000), at: now))
        // An expired report can be brought back, and a new one taken off early.
        XCTAssertFalse(times.isExpired(report("FIRE", hoursAgo: 7, keepUntil: now.addingTimeInterval(3600)), at: now))
        XCTAssertFalse(times.isExpired(report("FIRE", hoursAgo: 7, keepUntil: .distantFuture), at: now))
        XCTAssertTrue(times.isExpired(report("SHELTER", hoursAgo: 1, keepUntil: now.addingTimeInterval(-1)), at: now))
    }

    func testDistressNeverExpires() {
        let times = Lifetimes(hours: 1, byCategory: ["sos": 1])
        XCTAssertFalse(times.isExpired(report("SOS", hoursAgo: 500, keepUntil: now.addingTimeInterval(-1)), at: now))
    }

    func testLookingBack() {
        let old = report("FIRE", hoursAgo: 5), new = report("ROAD", hoursAgo: 1), times = Lifetimes(hours: 0, byCategory: ["fire": 3])
        var back = LookBack([old, new], now: now)
        XCTAssertEqual(back.hours, 6, "The shortest span that reaches the oldest")
        XCTAssertEqual(back.moment, now)
        func seen(_ hoursAgo: Double) -> [Bool] {
            back.moment = now.addingTimeInterval(-hoursAgo * 3600)
            return [old, new].map { back.shows($0, lifetimes: times) }
        }
        XCTAssertEqual(seen(5.5), [false, false])
        XCTAssertEqual(seen(5), [true, false])
        XCTAssertEqual(seen(1.5), [false, false], "It had expired by then")
        XCTAssertEqual(seen(0), [false, true])
        back.moment = back.start
        XCTAssertTrue(back.shows(report("SOS", hoursAgo: 0), lifetimes: times), "Looking back can't hide a distress message")
        back.step(0.5)
        XCTAssertEqual(back.moment, now.addingTimeInterval(-3 * 3600))
        back.step(2)
        XCTAssertEqual(back.moment, now)
        back.moment = back.start
        back.hours = 1
        XCTAssertEqual(back.moment, now.addingTimeInterval(-3600))
        XCTAssertEqual(LookBack([], now: now).hours, 1)
        XCTAssertEqual(LookBack([report("FIRE", hoursAgo: 900)], now: now).hours, 168)
    }

    func testTimesAreSaved() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lifetimes"))
        defer { defaults.removePersistentDomain(forName: "lifetimes") }
        let times = Lifetimes(hours: 24, byCategory: ["fire": 6, "shelter": 0])
        times.save(defaults)
        XCTAssertEqual(Lifetimes.load(defaults), times)
    }

    private func add(_ store: Store, packet: UInt32) throws {
        _ = try store.save(from: 1, packet: packet, channel: "DSM", text: "#FIRE x", at: now, radioSigned: false)
        try store.add(Report(from: 1, packet: packet, tag: "FIRE", details: "x", text: "#FIRE x", observedAt: now,
                             source: .unsigned, placement: .placed(here), saidHere: false))
    }

    func testAcceptedAndTimeAreSeparateDecisions() throws {
        let store = try Store(url: nil)
        try add(store, packet: 1)
        var report = try XCTUnwrap(store.reports().first)
        try store.keep(report, until: .distantFuture)
        try store.decide(report, .accepted, note: "neighbor called")
        report = try XCTUnwrap(store.reports().first)
        XCTAssertEqual(report.keepUntil, .distantFuture)
        XCTAssertEqual(report.verdict, .accepted)
        XCTAssertEqual(report.note, "neighbor called")
        XCTAssertTrue(report.status.contains("Unverified"))
        XCTAssertEqual(report.source, .unsigned)
        try store.keep(report, until: nil)
        report = try XCTUnwrap(store.reports().first)
        XCTAssertNil(report.keepUntil)
        XCTAssertEqual(report.verdict, .accepted)
    }

    func testDatabaseFromBuild5KeepsItsDecisions() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let store = try Store(url: url)
            try add(store, packet: 1)
            try store.decide(XCTUnwrap(store.reports().first), .verified, note: "saw it")
        }
        // Build 5's database had no such column.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "ALTER TABLE decisions DROP COLUMN keep_until; DROP TABLE incidents; DROP TABLE apart; DROP TABLE followups; ALTER TABLE messages DROP COLUMN from_file; ALTER TABLE signatures DROP COLUMN frame; DROP TABLE relays; DROP TABLE relay_parts; DROP TABLE coverage; ALTER TABLE notes DROP COLUMN uid; ALTER TABLE lines DROP COLUMN uid; DROP TABLE sync; DROP TABLE checks; DROP TABLE layers; DROP TABLE my_layers; DROP TABLE roles; DROP TABLE organizers; PRAGMA user_version = 5;", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        for _ in 1...2 {
            let upgraded = try Store(url: url)
            let report = try XCTUnwrap(upgraded.reports().first)
            XCTAssertEqual(report.verdict, .verified)
            XCTAssertEqual(report.note, "saw it")
            try upgraded.keep(report, until: now)
            XCTAssertEqual(try upgraded.reports().first?.keepUntil, now)
        }
    }
}

final class AreaTests: XCTestCase {
    /// A square with sides of about `meters`, closed.
    private func square(_ meters: Double) -> [Coordinate] {
        let up = meters / 111_320, across = up / cos(41.6 * .pi / 180)
        let a = Coordinate(latitude: 41.6, longitude: -93.6)
        return [a, .init(latitude: 41.6 + up, longitude: -93.6), .init(latitude: 41.6 + up, longitude: -93.6 + across),
                .init(latitude: 41.6, longitude: -93.6 + across), a]
    }

    func testSize() {
        XCTAssertEqual(MapLine.squareMeters(square(1000)), 1_000_000, accuracy: 100)
        XCTAssertEqual(MapLine.squareMeters(square(1000).reversed()), 1_000_000, accuracy: 100)
        XCTAssertEqual(MapLine.area(square(100)), "2.5 acres")
        XCTAssertEqual(MapLine.area(square(1000)), "247 acres")
        XCTAssertEqual(MapLine.area(square(3218.7)), "4.0 sq mi")
        XCTAssertFalse(MapLine.isArea(square(100).dropLast()), "An open path is a line")
    }

    func testInside() {
        let c = square(1000)
        XCTAssertTrue(MapLine.contains(c, .init(latitude: 41.604, longitude: -93.595)))
        for (lat, lon) in [(41.604, -93.61), (41.604, -93.58), (41.62, -93.595), (41.59, -93.595)] {
            XCTAssertFalse(MapLine.contains(c, .init(latitude: lat, longitude: lon)), "\(lat), \(lon)")
        }
        XCTAssertFalse(MapLine.contains(c.dropLast(), .init(latitude: 41.604, longitude: -93.595)))
        // An L shape: the missing corner is outside.
        let points = [(0.0, 0.0), (0, 2), (1, 2), (1, 1), (2, 1), (2, 0), (0, 0)]
        let l = points.map { Coordinate(latitude: 41.6 + $0.0 / 100, longitude: -93.6 + $0.1 / 100) }
        XCTAssertTrue(MapLine.contains(l, .init(latitude: 41.605, longitude: -93.585)))
        XCTAssertFalse(MapLine.contains(l, .init(latitude: 41.615, longitude: -93.585)))
        XCTAssertFalse(MapLine.crossesItself(l))
    }

    func testCrossedSidesHaveNoSize() {
        var bow = square(100)
        bow.swapAt(1, 2)
        XCTAssertTrue(MapLine.crossesItself(bow))
        XCTAssertFalse(MapLine.crossesItself(square(100)))
        XCTAssertEqual(MapLine.area(bow), "No size: its sides cross")
    }

    func testASavedAreaIsStillAnArea() throws {
        let store = try Store(url: nil)
        let odd = [(41.1234567891, -93.1), (41.2, -93.3333333333), (41.3, -93.2), (41.1234567891, -93.1)]
        try store.save(MapLine(name: "Drill", points: odd.map { Coordinate(latitude: $0.0, longitude: $0.1) }))
        XCTAssertTrue(try XCTUnwrap(store.lines().first).isArea)
    }
}
