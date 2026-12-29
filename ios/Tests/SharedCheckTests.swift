import CryptoKit
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let open = RadioChannel(index: 0, name: "", isPrimary: true, isPrivate: false)
private let text = "#ROAD 41.60000,-93.62500 | Tree down"

final class SharedCheckTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Sample: Decodable { var text: String; var radio, packet: UInt32; var companion: String? }
        struct Case: Decodable { var name, report: String; var frames: [String]; var checked: Bool }
        struct Refused: Decodable { var name, frame: String }
        var checker: String
        var reports: [String: Sample]
        var cases: [Case]
        var refused: [Refused]
    }

    private var store: Store!
    private var inbox: Inbox!
    private var outbox: Outbox!
    private let mine = Curve25519.Signing.PrivateKey()

    override func setUpWithError() throws { try reset() }

    private func reset() throws {
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
        outbox = Outbox(store: store)
        try store.rememberMyKey(mine.publicKey.rawRepresentation)
    }

    private func vectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shared-checks-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }
    private func bytes(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! })
    }

    private func hear(_ payload: Data, port: Int = 256, from: UInt32 = 8, packet: UInt32 = .random(in: 1...UInt32.max), channel: RadioChannel = dsm) throws {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (from, MeshPacket.broadcast, channel.index, packet, port, payload)
        _ = try inbox.receive(heard, channel: channel, now: now)
    }
    private func hear(_ text: String, from: UInt32 = 7, packet: UInt32 = 9, channel: RadioChannel = dsm) throws {
        try hear(Data(text.utf8), port: MeshPacket.Port.text, from: from, packet: packet, channel: channel)
    }
    private func report() throws -> Report { try XCTUnwrap(store.reports().first) }
    private func check(_ key: Curve25519.Signing.PrivateKey, _ checked: Bool = true, time: UInt32 = 100) throws -> Data {
        try SharedCheck.frame(try XCTUnwrap(report().checkSubject), checked: checked, time: time, key: key)
    }
    private func verified() throws -> Report {
        try hear(text)
        try store.decide(try report(), .verified)
        return try report()
    }
    private func share(_ checked: Bool, channel: RadioChannel = dsm, at date: Date = now) throws {
        try outbox.share(try report(), checked: checked, key: mine, channel: channel, now: date)
    }
    /// Hands over the next message and returns it.
    @discardableResult
    private func send(_ state: OutgoingState = .sent, at date: Date = now) throws -> Outgoing? {
        guard let item = try outbox.next(channels: [dsm], now: date)?.item else { return nil }
        try outbox.begin(item, from: 1, now: date)
        return try outbox.finish(packet: item.packet, state)
    }

    // MARK: Receiving

    func testSharedExamples() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.cases.isEmpty)
        for example in vectors.cases {
            for early in [false, true] {
                try reset()
                let sample = try XCTUnwrap(vectors.reports[example.report])
                func arrive() throws {
                    if let companion = sample.companion { try hear(bytes(companion), from: sample.radio) }
                    try hear(sample.text, from: sample.radio, packet: sample.packet)
                }
                if !early { try arrive() }
                for frame in example.frames { try hear(bytes(frame)) }
                if early { try arrive() }
                XCTAssertEqual(try report().checks.unknown, example.checked ? 1 : 0, "\(example.name), \(early ? "before" : "after")")
                XCTAssertNil(try report().verdict)
                XCTAssertEqual(try store.reports().count, 1)
            }
        }
        for example in vectors.refused { XCTAssertNil(SharedCheck(bytes(example.frame)), example.name) }
        XCTAssertNil(DIA1.check(bytes(vectors.cases[0].frames[0])), "Readers of signatures ignore these")
        XCTAssertNil(RelayFrame(bytes(vectors.cases[0].frames[0])))
    }

    func testAnyFlippedByteFails() throws {
        try hear(text)
        let frame = try check(mine)
        XCTAssertEqual(frame.count, 145)
        for i in frame.indices {
            var bad = frame
            bad[i] ^= 1
            XCTAssertNil(SharedCheck(bad), "byte \(i)")
        }
    }

    func testNamesContactsAndCountsOthers() throws {
        try hear(text)
        let ann = Curve25519.Signing.PrivateKey(), gone = Curve25519.Signing.PrivateKey()
        for key in [ann, gone, .init()] { try hear(try check(key)) }
        try store.add(DIA1.Contact(publicKey: ann.publicKey.rawRepresentation, callsign: "Ann"))
        try store.add(DIA1.Contact(publicKey: gone.publicKey.rawRepresentation, callsign: "Gone"))
        try store.revoke(gone.publicKey.rawRepresentation)
        XCTAssertEqual(try report().checks.contacts, ["Ann"])
        XCTAssertEqual(try report().checks.unknown, 1)
    }

    func testOnlyOnTheSamePrivateChannel() throws {
        try hear(text)
        let frame = try check(.init())
        try hear(frame, channel: RadioChannel(index: 2, name: "Other", isPrimary: false, isPrivate: true))
        try hear(frame, channel: open)
        XCTAssertEqual(try report().checks, ReportChecks())
        try hear(frame)
        XCTAssertEqual(try report().checks.unknown, 1)
    }

    func testNeverAboutDistressAlertsOrDamagedText() throws {
        let alert = "#WEATHER NOLOC | Tornado Warning until 8:00 PM: Polk [SAME TOR \(try sameTime())+0045 KDMX-NWS 019153]"
        for bad in ["#SOS 41.60,-93.62 | help", alert, "#ROAD 41.60,-93.62 | tr\u{FFFD}e"] {
            try reset()
            try hear(bad)
            XCTAssertNil(try report().checkSubject, bad)
            try store.decide(try report(), .verified)
            XCTAssertThrowsError(try share(true), bad)
        }
    }
    private func sameTime() throws -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let day = try XCTUnwrap(calendar.ordinality(of: .day, in: .year, for: now))
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        return String(format: "%03d%02d%02d", day, parts.hour!, parts.minute!)
    }

    func testStrangersCannotPushOutContacts() throws {
        try hear(text)
        let ann = Curve25519.Signing.PrivateKey()
        try store.add(DIA1.Contact(publicKey: ann.publicKey.rawRepresentation, callsign: "Ann"))
        for (i, key) in ([ann] + (0..<20).map { _ in .init() }).enumerated() {
            let frame = try check(key)
            try store.save(try XCTUnwrap(SharedCheck(frame)), frame: frame, channel: "DSM", at: now.addingTimeInterval(Double(i)), keep: 5)
        }
        XCTAssertEqual(try report().checks.contacts, ["Ann"])
        XCTAssertEqual(try report().checks.unknown, 4)
    }

    // MARK: Sending

    func testVerifyingSendsNothing() throws {
        XCTAssertTrue(try verified().canShareCheck)
        XCTAssertTrue(try store.outgoing().isEmpty)
        XCTAssertNil(try report().checks.mine)
    }

    func testSharesAndTakesBack() throws {
        _ = try verified()
        try share(true)
        let first = try XCTUnwrap(try send()?.data.flatMap(SharedCheck.init))
        XCTAssertEqual(try report().checks.mine?.checked, true)
        XCTAssertEqual(try report().checks.mine?.item?.state, .sent)
        XCTAssertEqual(try report().checks.unknown, 0, "Your own key isn't someone else")
        // Changing your mind sends nothing by itself.
        try store.decide(try report(), nil)
        XCTAssertNil(try outbox.next(channels: [dsm], now: now))
        // Even with the clock set back.
        try share(false, at: now.addingTimeInterval(-5000))
        let second = try XCTUnwrap(try outbox.next(channels: [dsm], now: now.addingTimeInterval(-5000))?.item.data.flatMap(SharedCheck.init))
        XCTAssertFalse(second.checked)
        XCTAssertEqual(second.time, first.time + 1)
        XCTAssertEqual(try report().checks.mine?.checked, false)
        XCTAssertThrowsError(try share(true), "It isn't verified any more")
    }

    func testTakingBackWhatNeverLeftSendsNothing() throws {
        _ = try verified()
        try share(true)
        try share(false)
        XCTAssertTrue(try store.outgoing().isEmpty)
        XCTAssertNil(try report().checks.mine)
        // One that may have gone does need taking back.
        try share(true)
        try send(.uncertain)
        try share(false)
        XCTAssertEqual(try outbox.next(channels: [dsm], now: now)?.item.data.flatMap(SharedCheck.init)?.checked, false)
    }

    func testAskingTwiceQueuesOne() throws {
        _ = try verified()
        try share(true)
        try share(true)
        XCTAssertEqual(try store.outgoing().count, 1)
    }

    func testNotForYourOwnReports() throws {
        let signed = try DIA1.sign(text, key: mine, observedAt: now)
        try hear(signed.text)
        try hear(signed.companion, from: 7)
        try store.decide(try report(), .verified)
        XCTAssertFalse(try report().canShareCheck)
        XCTAssertThrowsError(try share(true))
    }

    func testOnlyOnPrivateChannels() throws {
        _ = try verified()
        XCTAssertThrowsError(try share(true, channel: open)) { XCTAssertTrue($0 is Outbox.NeedsPrivateChannel) }
    }

    func testMessagesGoFirst() throws {
        _ = try verified()
        try share(true)
        try outbox.add(.chat, "hello", channel: dsm, now: now)
        XCTAssertEqual(try send()?.kind, .chat)
        XCTAssertEqual(try send()?.kind, .check)
    }

    func testAReplacedKeySendsNothingMore() throws {
        _ = try verified()
        try share(true)
        XCTAssertEqual(try store.outgoing().first?.signingKey, mine.publicKey.rawRepresentation)
        try store.retireMyKey(mine.publicKey.rawRepresentation, callsign: "Me")
        XCTAssertNil(try outbox.next(channels: [dsm], now: now))
        XCTAssertNil(try report().checks.mine)
        XCTAssertThrowsError(try share(true))
    }

    func testHeardFromYourOtherDevice() throws {
        _ = try verified()
        try hear(try check(mine))
        XCTAssertEqual(try report().checks.mine, .init(checked: true, item: nil))
        try share(false)
        XCTAssertEqual(try send()?.data.flatMap(SharedCheck.init)?.checked, false)
    }
}
