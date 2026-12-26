import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_798_200_000)
private let dsm = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
private let open = RadioChannel(index: 0, name: "", isPrimary: true, isPrivate: false)

final class BitcoinRelayTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Output: Decodable { var amount: UInt64; var address: String }
        struct Transaction: Decodable { var network: UInt8; var raw, txid: String; var outputs: [Output]; var frames: [String] }
        struct Bad: Decodable { var frames: [String] }
        var transactions: [Transaction]
        var refuseTransactions, refuseFrames: [String: String]
        var badTransfer: Bad
    }

    private var vectors: Vectors!
    private var store: Store!
    private var inbox: Inbox!
    private var example: Vectors.Transaction { vectors.transactions[0] }

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "bitcoin-relay-vectors", withExtension: "json"))
        vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: nil)
    }

    private func bytes(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! })
    }
    @discardableResult
    private func hear(_ frame: Data, from: UInt32 = 5, at: Date = now, channel: RadioChannel = dsm) throws -> Bool {
        var heard = MeshPacket()
        (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (from, MeshPacket.broadcast, channel.index, .random(in: 1...UInt32.max), 256, frame)
        return try inbox.receive(heard, channel: channel, now: at)
    }
    private func frames(_ i: Int...) -> [Data] { i.map { bytes(example.frames[$0]) } }

    func testSharedExamples() throws {
        for example in vectors.transactions {
            let transaction = try BitcoinTransaction(hex: example.raw), network = try XCTUnwrap(BitcoinNetwork(rawValue: example.network))
            XCTAssertEqual(transaction.txid, example.txid)
            XCTAssertEqual(transaction.outputs.map(\.amount), example.outputs.map(\.amount))
            XCTAssertEqual(transaction.outputs.map { $0.address(on: network) }, example.outputs.map(\.address))
            XCTAssertEqual(RelayFrame.split(transaction, network: network).map { DIA1.hex($0.encoded) }, example.frames)
        }
        for (why, hex) in vectors.refuseTransactions { XCTAssertThrowsError(try BitcoinTransaction(hex: hex), why) }
        for (why, hex) in vectors.refuseFrames { XCTAssertNil(RelayFrame(bytes(hex)), why) }
        XCTAssertNil(DIA1.check(bytes(example.frames[0])), "Readers of signatures ignore these")
    }

    func testSaysWhatIsWrong() {
        func problem(_ hex: String) -> BitcoinTransaction.Problem? {
            do { _ = try BitcoinTransaction(hex: hex); return nil } catch { return error as? BitcoinTransaction.Problem }
        }
        XCTAssertEqual(problem(vectors.refuseTransactions["unsigned"]!), .notSigned)
        XCTAssertEqual(problem("cHNidP8BAHUCAAAA"), .partlySigned)
        XCTAssertEqual(problem("abandon abandon ability"), .notHex)
        XCTAssertEqual(problem("ＡＢ"), .notHex)
        XCTAssertEqual(problem(String(repeating: "00", count: 2433)), .tooBig(2433))
        XCTAssertNil(problem(example.raw.uppercased().enumerated().map { $0 % 60 == 59 ? "\($1)\n" : "\($1)" }.joined()))
    }

    /// Whatever arrives, reading it must end in a transaction or an error.
    func testDamagedBytesNeverCrash() throws {
        let raw = bytes(example.raw)
        for cut in 0..<raw.count { XCTAssertThrowsError(try BitcoinTransaction(raw.prefix(cut))) }
        for i in raw.indices { for value: UInt8 in [0, 0x7f, 0xfd, 0xfe, 0xff] {
            var changed = raw
            changed[i] = value
            _ = try? BitcoinTransaction(changed)
        } }
    }

    func testAddresses() {
        func address(_ script: String, _ network: BitcoinNetwork) -> String? { BitcoinTransaction.Output(amount: 1, script: bytes(script)).address(on: network) }
        // From BIP 173 and BIP 350.
        XCTAssertEqual(address("0014751e76e8199196d454941c45d1b3a323f1433bd6", .main), "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4")
        XCTAssertEqual(address("00201863143c14c5166804bd19203356da136c985678cd4d27a1b8c6329604903262", .testnet),
                       "tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7")
        XCTAssertEqual(address("512079be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798", .main),
                       "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0")
        XCTAssertNil(address("6a0548656c6c6f", .main))
        XCTAssertNil(address("", .main))
        XCTAssertEqual(BitcoinTransaction.Output(amount: 123_456_789, script: Data()).bitcoin, "1.23456789 BTC")
        XCTAssertEqual(BitcoinTransaction.Output(amount: 1, script: Data()).bitcoin, "0.00000001 BTC")
    }

    func testArrivesInAnyOrder() throws {
        for frame in frames(2, 0) { XCTAssertTrue(try hear(frame)) }
        XCTAssertFalse(try hear(frames(0)[0]), "A repeat changes nothing")
        XCTAssertEqual(try store.partialRelays(now: now).map(\.missing), [[2]])
        XCTAssertTrue(try store.relays().isEmpty)
        try hear(frames(1)[0])
        let relay = try XCTUnwrap(store.relays().first)
        XCTAssertEqual(relay.transaction.txid, example.txid)
        XCTAssertEqual(relay.from, 5)
        XCTAssertTrue(try store.partialRelays(now: now).isEmpty)
        XCTAssertFalse(try hear(frames(0)[0]), "Sent again after it all arrived")
        XCTAssertTrue(try store.partialRelays(now: now).isEmpty)
        XCTAssertTrue(try store.reports().isEmpty)
        XCTAssertEqual(try store.messageCount(), 0)
    }

    func testMixedSendersAndPublicChannel() throws {
        try hear(frames(0)[0], from: 5)
        for frame in frames(1, 2) { try hear(frame, from: 6) }
        XCTAssertTrue(try store.relays().isEmpty)
        XCTAssertEqual(try store.partialRelays(now: now).count, 2)
        XCTAssertFalse(try hear(frames(0)[0], from: 7, channel: open))
        XCTAssertEqual(try store.partialRelays(now: now).count, 2)
    }

    func testChangedPartsAreThrownAway() throws {
        for frame in vectors.badTransfer.frames { try hear(bytes(frame)) }
        XCTAssertTrue(try store.relays().isEmpty)
        XCTAssertTrue(try store.partialRelays(now: now).isEmpty)
        // Two versions of one part.
        try hear(bytes(vectors.badTransfer.frames[2]))
        try hear(frames(2)[0])
        XCTAssertTrue(try store.partialRelays(now: now).isEmpty)
        for frame in frames(0, 1, 2) { try hear(frame) }
        XCTAssertEqual(try store.relays().count, 1, "A clean copy still works afterwards")
    }

    func testUnfinishedOnesAreBounded() throws {
        for node: UInt32 in 1...25 { try hear(frames(0)[0], from: node, at: now.addingTimeInterval(Double(node))) }
        let left = try store.partialRelays(now: now)
        XCTAssertEqual(left.count, Store.unfinishedRelays)
        XCTAssertFalse(left.contains { $0.senderName == "!00000001" })
        try hear(frames(0)[0], from: 99, at: now.addingTimeInterval(90_000))
        XCTAssertEqual(try store.partialRelays(now: now.addingTimeInterval(90_000)).count, 1)
    }

    func testGoesOutLastInOrderAndCanBeResent() throws {
        let outbox = Outbox(store: store), transaction = try BitcoinTransaction(hex: example.raw)
        XCTAssertThrowsError(try outbox.add(transaction, network: .main, channel: open, now: now))
        XCTAssertTrue(try store.outgoing().isEmpty)
        try outbox.add(transaction, network: .main, channel: dsm, now: now)
        try outbox.add(.chat, "hello", channel: dsm, packet: 1, now: now)
        try outbox.add(.report, "#INFO NOLOC | x", channel: dsm, packet: 2, now: now)
        var sent: [Outgoing] = []
        while let next = try outbox.next(channels: [dsm], now: now)?.item {
            try outbox.begin(next, from: 9, now: now)
            sent.append(try XCTUnwrap(outbox.finish(packet: next.packet, .sent)))
        }
        XCTAssertEqual(sent.map(\.kind), [.report, .chat, .relay, .relay, .relay])
        XCTAssertEqual(sent.compactMap(\.data).map(DIA1.hex), example.frames)
        try outbox.add(transaction, network: .main, parts: [1], channel: dsm, now: now)
        let queue = try store.outgoing().filter { $0.kind == .relay }
        XCTAssertEqual(queue.count, 3)
        let again = try XCTUnwrap(queue.first { $0.state == .waiting })
        XCTAssertEqual(again.data.flatMap(RelayFrame.init)?.part, 1)
        XCTAssertFalse(sent.map(\.packet).contains(again.packet), "A new packet number, or radios would ignore it")
        XCTAssertEqual(try store.relays().count, 1)
        XCTAssertNil(try store.relays().first?.from)
        try store.delete(try XCTUnwrap(store.relays().first))
        XCTAssertFalse(try store.outgoing().contains { $0.kind == .relay })
    }
}
