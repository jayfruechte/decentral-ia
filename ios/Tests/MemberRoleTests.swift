import CryptoKit
import SQLite3
import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let psk = Data(repeating: 7, count: 32)
private let tag = MemberRole.tag(channelKey: psk)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true, tag: tag)
private typealias Key = Curve25519.Signing.PrivateKey

private extension Curve25519.Signing.PrivateKey { var raw: Data { publicKey.rawRepresentation } }

final class MemberRoleTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable { var name: String; var frames: [String]; var role: UInt8 }
        struct Refused: Decodable { var name, frame: String }
        var channelKey, channel, organizer, member: String
        var cases: [Case]
        var refused: [Refused]
    }

    private var store: Store!
    private var inbox: Inbox!
    private var outbox: Outbox!
    private let mine = Key(), ann = Key(), bob = Key()

    override func setUpWithError() throws { try reset() }

    private func reset() throws {
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
        outbox = Outbox(store: store)
        try store.rememberMyKey(mine.raw)
    }

    private func vectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "member-roles-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }
    private func bytes(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! })
    }

    private func hear(_ payload: Data, port: Int = 256, packet: UInt32 = .random(in: 1...UInt32.max), channel: RadioChannel = dsm) throws {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (7, MeshPacket.broadcast, channel.index, packet, port, payload)
        _ = try inbox.receive(heard, channel: channel, now: now)
    }
    private func add(_ key: Key, _ name: String) throws { try store.add(DIA1.Contact(publicKey: key.raw, callsign: name)) }
    /// Ann is a contact, and this phone's owner chose her as organizer.
    private func followAnn() throws {
        try add(ann, "Ann")
        try store.setOrganizer(ann.raw, of: tag)
    }
    private func tell(_ rights: MemberRole.Rights, about member: Data, by key: Key, time: UInt32 = 100, channel: Data = tag) throws {
        try hear(try MemberRole.frame(rights, for: member, channel: channel, time: time, key: key))
    }
    private func roles() throws -> GroupRoles? { try store.groupRoles(of: tag) }
    private func rights(_ key: Key) throws -> MemberRole.Rights { try roles()?.members[key.raw] ?? [] }
    @discardableResult
    private func send(_ state: OutgoingState = .sent, at date: Date = now) throws -> MemberRole? {
        guard let item = try outbox.next(channels: [dsm], now: date)?.item else { return nil }
        try outbox.begin(item, from: 1, now: date)
        try outbox.finish(packet: item.packet, state)
        return item.data.flatMap(MemberRole.init)
    }

    // MARK: Receiving

    func testSharedExamples() throws {
        let vectors = try vectors(), organizer = bytes(vectors.organizer), channel = bytes(vectors.channel)
        XCTAssertFalse(vectors.cases.isEmpty)
        XCTAssertEqual(MemberRole.tag(channelKey: bytes(vectors.channelKey)), channel)
        let heardOn = RadioChannel(index: 1, name: "Block", isPrimary: false, isPrivate: true, tag: channel)
        for example in vectors.cases {
            try reset()
            try store.add(DIA1.Contact(publicKey: organizer, callsign: "Ann"))
            try store.setOrganizer(organizer, of: channel)
            for frame in example.frames { try hear(bytes(frame), channel: heardOn) }
            XCTAssertEqual(try store.groupRoles(of: channel)?.members[bytes(vectors.member)]?.rawValue ?? 0, example.role, example.name)
        }
    }

    func testRefuses() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.refused.isEmpty)
        for example in vectors.refused { XCTAssertNil(MemberRole(bytes(example.frame)), example.name) }
        let good = bytes(vectors.cases[0].frames[0])
        XCTAssertNotNil(MemberRole(good))
        XCTAssertNil(DIA1.check(good), "Readers of signatures ignore these")
        XCTAssertNil(SharedCheck(good), "Readers of checks ignore these")
    }

    func testARadioChannelIsNamedByItsKey() throws {
        func field(_ number: UInt8, _ data: Data) -> Data { Data([number << 3 | 2, UInt8(data.count)]) + data }
        func channel(_ key: Data, _ name: String) throws -> RadioChannel {
            try RadioChannel(Data([8, 1]) + field(2, field(2, key) + field(3, Data(name.utf8))) + Data([24, 2]))
        }
        XCTAssertEqual(try channel(psk, "DSM").tag, tag)
        XCTAssertEqual(try channel(psk, "Renamed").tag, tag)
        XCTAssertNotEqual(try channel(Data(repeating: 8, count: 32), "DSM").tag, tag)
        XCTAssertNil(try channel(Data([1]), "").tag, "The published key isn't private")
    }

    func testChannelsSavedByAnOlderVersionStillLoad() throws {
        let old = #"[{"index":1,"name":"DSM","isPrimary":false,"isEnabled":true,"isPrivate":true}]"#
        let channel = try XCTUnwrap(JSONDecoder().decode([RadioChannel].self, from: Data(old.utf8)).first)
        XCTAssertNil(channel.tag)
        XCTAssertThrowsError(try outbox.give(.reports, to: bob.raw, key: mine, channel: channel))
    }

    func testNobodyIsOrganizerUntilChosen() throws {
        try add(ann, "Ann")
        try tell(.all, about: bob.raw, by: ann)
        XCTAssertNil(try roles())
        try store.setOrganizer(ann.raw, of: tag)
        XCTAssertEqual(try rights(bob), .all)
        try store.setOrganizer(nil, of: tag)
        XCTAssertNil(try roles())
    }

    func testOnlyOnThePrivateChannelItNames() throws {
        try followAnn()
        let frame = try MemberRole.frame(.all, for: bob.raw, channel: tag, time: 100, key: ann)
        try hear(frame, channel: RadioChannel(index: 2, name: "Other", isPrimary: false, isPrivate: true, tag: Data(repeating: 1, count: 16)))
        try hear(frame, channel: RadioChannel(index: 0, name: "", isPrimary: true, isPrivate: false))
        XCTAssertEqual(try rights(bob), [])
        try hear(frame)
        XCTAssertEqual(try rights(bob), .all)
    }

    func testRevokingEitherOneEndsIt() throws {
        try followAnn()
        try add(bob, "Bob")
        try tell(.all, about: bob.raw, by: ann)
        try store.revoke(bob.raw)
        XCTAssertEqual(try rights(bob), [])
        let cat = Key()
        try tell(.all, about: cat.raw, by: ann)
        XCTAssertEqual(try rights(cat), .all)
        try store.revoke(ann.raw)
        XCTAssertNil(try roles())
        try tell(.all, about: Key().raw, by: ann)
        try store.setOrganizer(ann.raw, of: tag)
        XCTAssertNil(try roles())
    }

    func testStrangersAreNotKeptAndAnOrganizerHasALimit() throws {
        let stranger = Key()
        try tell(.all, about: bob.raw, by: stranger)
        XCTAssertNil(try store.role(of: bob.raw, by: stranger.raw, channel: tag))
        try followAnn()
        func save(_ rights: MemberRole.Rights, _ member: Key, _ time: UInt32) throws -> Bool {
            let frame = try MemberRole.frame(rights, for: member.raw, channel: tag, time: time, key: ann)
            return try store.save(try XCTUnwrap(MemberRole(frame)), frame: frame, at: now, keep: 2)
        }
        let cat = Key()
        XCTAssertTrue(try save(.all, bob, 100))
        XCTAssertTrue(try save([], cat, 100))
        XCTAssertFalse(try save(.all, Key(), 100))
        // A full list still takes changes, and never forgets what was taken back.
        XCTAssertTrue(try save([], bob, 101))
        XCTAssertFalse(try save(.all, cat, 99))
    }

    func testAnUpdateKeepsWhatWasThere() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        store = try Store(url: url)
        try add(ann, "Ann")
        store = nil
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE roles; DROP TABLE organizers; PRAGMA user_version = 14", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        store = try Store(url: url)
        inbox = Inbox(store: store, streets: nil)
        XCTAssertEqual(try store.contacts().map(\.callsign), ["Ann"])
        try store.setOrganizer(ann.raw, of: tag)
        try tell(.all, about: bob.raw, by: ann)
        store = try Store(url: url)
        XCTAssertEqual(try rights(bob), .all)
    }

    // MARK: Showing

    func testLabels() throws {
        try followAnn()
        try tell([.reports, .checks], about: bob.raw, by: ann)
        let roles = try XCTUnwrap(roles())
        XCTAssertEqual(roles.label(for: bob.raw, .reports), "Ann chose them to send reports")
        XCTAssertNil(roles.label(for: bob.raw, .followUps))
        XCTAssertNil(roles.label(for: Key().raw, .reports), "No role shows nothing")
        XCTAssertNil(roles.label(for: nil, .reports), "Unsigned")
        XCTAssertEqual(roles.label(for: ann.raw, .reports), "The group's organizer")
        XCTAssertEqual(roles.chosen(among: [.init(key: bob.raw, callsign: "Bob"), .init(key: Key().raw, callsign: "Cat")]),
                       "Ann chose Bob to check reports")
        XCTAssertNil(roles.chosen(among: [.init(key: Key().raw)]))
    }

    func testARoleChangesNothingAboutAReport() throws {
        try followAnn()
        let signed = try DIA1.sign("#ROAD 41.60000,-93.62500 | Tree down", key: bob)
        try hear(Data(signed.text.utf8), port: MeshPacket.Port.text, packet: 9)
        try hear(signed.companion)
        let before = try store.reports()
        XCTAssertEqual(before.first?.signerKey, bob.raw)
        try tell(.all, about: bob.raw, by: ann)
        XCTAssertEqual(try store.reports(), before)
    }

    // MARK: Giving

    private func organize() throws {
        try store.setOrganizer(mine.raw, of: tag)
        try add(bob, "Bob")
    }
    private func give(_ rights: MemberRole.Rights, at date: Date = now) throws {
        try outbox.give(rights, to: bob.raw, key: mine, channel: dsm, now: date)
    }

    func testGivingNeedsEveryPiece() throws {
        try add(bob, "Bob")
        XCTAssertThrowsError(try give(.reports), "Not the organizer")
        try store.setOrganizer(mine.raw, of: tag)
        XCTAssertThrowsError(try outbox.give(.reports, to: mine.raw, key: mine, channel: dsm), "Yourself")
        XCTAssertThrowsError(try outbox.give(.reports, to: Key().raw, key: mine, channel: dsm), "Not a contact")
        XCTAssertThrowsError(try give([]), "Nothing to take back")
        try give(.reports)
        try store.revoke(bob.raw)
        XCTAssertThrowsError(try give(.checks), "Revoked")
    }

    func testGiveSendAgainAndTakeBack() throws {
        try organize()
        try give(.reports)
        try give([])
        XCTAssertNil(try send(), "Nobody was told, so nothing goes out")
        try give([.reports, .checks])
        let first = try XCTUnwrap(send())
        try give([.reports, .checks])
        let again = try XCTUnwrap(send())
        // The clock went back.
        try give([], at: now.addingTimeInterval(-5000))
        let taken = try XCTUnwrap(send(at: now.addingTimeInterval(-5000)))
        XCTAssertEqual([first.rights, again.rights, taken.rights], [[.reports, .checks], [.reports, .checks], []])
        XCTAssertTrue(first.time < again.time && again.time < taken.time)
        XCTAssertEqual(try store.givenRoles(by: mine.raw, channel: tag)[bob.raw]?.item?.state, .sent)
        XCTAssertNil(try roles()?.members[bob.raw])
    }

    func testAChangeReplacesOneStillWaiting() throws {
        try organize()
        try give(.reports)
        try give(.checks)
        XCTAssertEqual(try send()?.rights, .checks)
        XCTAssertNil(try send())
    }

    func testMessagesGoFirstAndOldOnesWait() throws {
        try organize()
        try give(.reports)
        try outbox.add(.chat, "Hello", channel: dsm, now: now)
        XCTAssertNil(try send(), "The chat went first")
        XCTAssertNil(try outbox.next(channels: [dsm], now: now.addingTimeInterval(1000)))
        XCTAssertNotNil(try send())
    }

    func testNeverGoesOutUnderANewChannelKey() throws {
        try organize()
        try give(.reports)
        var changed = dsm
        changed.tag = MemberRole.tag(channelKey: Data(repeating: 9, count: 32))
        XCTAssertNil(try outbox.next(channels: [changed], now: now))
        XCTAssertNil(try store.groupRoles(of: changed.tag!))
    }

    func testReplacingYourKeyStopsWhatsWaiting() throws {
        try organize()
        try give(.reports)
        try store.retireMyKey(mine.raw, callsign: "Me")
        XCTAssertNil(try send())
        XCTAssertNil(try roles())
    }
}
