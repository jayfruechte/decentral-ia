import XCTest
@testable import DecentralIA

private func channel(_ index: Int, _ name: String) -> RadioChannel { RadioChannel(index: index, name: name, isPrimary: index == 0, isPrivate: true) }
private let block = channel(1, "Block"), school = channel(2, "School"), church = channel(3, "Church")
private let all = [block, school, church]

final class ListeningTests: XCTestCase {
    func testOnlyWhatWasChosen() {
        let listening = Listening(main: block, others: ["School"])
        XCTAssertEqual(listening.channel(at: 1, among: all), block)
        XCTAssertEqual(listening.channel(at: 2, among: all), school)
        XCTAssertNil(listening.channel(at: 3, among: all))
        XCTAssertNil(listening.channel(at: 7, among: all))
        XCTAssertNil(Listening(others: ["Gone"]).channel(at: 1, among: all))
    }

    func testASharedNameIsNotGuessed() {
        let twin = channel(4, "School"), listening = Listening(main: block, others: ["School"])
        XCTAssertNil(listening.channel(at: 2, among: all + [twin]))
        XCTAssertNil(listening.channel(at: 4, among: all + [twin]))
        XCTAssertEqual(Listening(main: twin).channel(at: 4, among: all + [twin]), twin, "The main one was picked itself")
    }

    func testMovingBetweenHeardChannelsKeepsBoth() {
        var listening = Listening(main: block, others: ["School"])
        listening.move(to: school)
        XCTAssertEqual(listening, Listening(main: school, others: ["Block"]))
        listening.move(to: church)
        XCTAssertEqual(listening, Listening(main: church, others: ["Block"]), "One that wasn't heard replaces the main one")
        listening.move(to: church)
        XCTAssertEqual(listening, Listening(main: church, others: ["Block"]))
    }

    func testReportsKeepTheirOwnChannel() throws {
        let store = try Store(url: nil), inbox = Inbox(store: store, streets: nil)
        let listening = Listening(main: block, others: ["School"])
        for index in 1...3 {
            var packet = MeshPacket()
            (packet.from, packet.to, packet.channel, packet.id, packet.port) = (7, MeshPacket.broadcast, index, UInt32(index), MeshPacket.Port.text)
            packet.payload = Data("#ROAD 41.60000,-93.62500 | On \(index)".utf8)
            _ = try inbox.receive(packet, channel: listening.channel(at: packet.channel, among: all))
        }
        XCTAssertEqual(Set(try store.reports().map(\.channel)), ["Block", "School"])
    }

    func testFilterByChannel() throws {
        var report = Report(from: 1, packet: 1, tag: "ROAD", details: "", text: "", observedAt: Date(), source: .unsigned,
                            placement: .needsReview(""), saidHere: false)
        report.channel = "School"
        var filter = ReportFilter(hiddenChannels: ["Block"])
        XCTAssertTrue(filter.isOn && filter.shows(report))
        filter.hiddenChannels = ["School"]
        XCTAssertFalse(filter.shows(report))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "listening-tests"))
        defer { defaults.removePersistentDomain(forName: "listening-tests") }
        filter.save(defaults)
        XCTAssertEqual(ReportFilter.load(defaults), filter)
    }
}
