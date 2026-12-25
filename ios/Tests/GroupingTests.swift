import XCTest
@testable import DecentralIA

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let here = Coordinate(latitude: 41.6, longitude: -93.625)

final class GroupingTests: XCTestCase {
    /// Meters north of `here`.
    private func north(_ meters: Double) -> Coordinate { Coordinate(latitude: here.latitude + meters / 111_320, longitude: here.longitude) }

    private func report(_ id: Int64, _ tag: String = "FIRE", minutes: Double = 0, at place: Coordinate? = here, incident: Int64? = nil) -> Report {
        Report(id: id, from: 1, packet: UInt32(id), tag: tag, details: "", text: "", observedAt: now.addingTimeInterval(minutes * 60),
               source: .unsigned, placement: place.map { .placed($0) } ?? .needsReview(""), saidHere: false, incident: incident)
    }

    private func matches(_ reports: [Report], apart: Set<Grouping.Apart> = []) -> [Int64: [Int64]] {
        Grouping.suggestions(reports, apart: apart).mapValues { $0.map(\.id) }
    }

    func testNearInPlaceTimeAndKind() {
        XCTAssertEqual(matches([report(1), report(2, minutes: 100, at: north(200))]), [1: [2], 2: [1]])
        XCTAssertEqual(matches([report(1), report(2, at: north(300))]), [:])
        XCTAssertEqual(matches([report(1), report(2, minutes: 121)]), [:])
        XCTAssertEqual(matches([report(1), report(2, "ROAD")]), [:])
        XCTAssertEqual(matches([report(1, "TREE"), report(2, "BEES")]), [:])
        XCTAssertEqual(matches([report(1, "TREE"), report(2, "tree")]), [1: [2], 2: [1]])
    }

    func testSourcesAreCountedOnce() {
        func from(_ radio: UInt32, _ signer: Signer? = nil, key: UInt8 = 0) -> Report {
            Report(from: radio, packet: 1, tag: "FIRE", details: "", text: "", observedAt: now, source: .unsigned, placement: .placed(here),
                   saidHere: false, signerKey: signer == nil ? nil : Data([key]), signer: signer)
        }
        var mine = from(9)
        mine.delivery = .sent
        XCTAssertEqual(SourceCount([from(1), from(1), from(1)]).label, "1 source: 1 unsigned")
        XCTAssertEqual(SourceCount([from(1), from(2), mine, from(9, .me, key: 9)]).label, "3 sources: you, 2 unsigned")
        // One key heard from two radios, and an unsigned report from a radio that also signed one.
        XCTAssertEqual(SourceCount([from(1, .contact("A"), key: 1), from(2, .contact("A"), key: 1), from(2)]).label, "1 source: 1 contact")
        XCTAssertEqual(SourceCount([from(1, .contact("A"), key: 1), from(2, .contact("B"), key: 2), from(3, .unknown, key: 3), from(4)]).label,
                       "4 sources: 2 contacts, 1 other signed, 1 unsigned")
        XCTAssertEqual(SourceCount([from(1, .revoked("A"), key: 1), from(2)]).label, "1 source: 1 unsigned. Not counted: 1 revoked")
    }

    func testDistressDeclinedAndUnplacedAreLeftOut() {
        XCTAssertEqual(matches([report(1, "SOS"), report(2, "SOS")]), [:])
        XCTAssertEqual(matches([report(1), report(2, at: nil)]), [:])
        var declined = report(2)
        declined.verdict = .declined
        XCTAssertEqual(matches([report(1), declined]), [:])
    }

    func testAGroupIsMeasuredFromItsOldestReport() {
        let group = [report(1, incident: 5), report(2, minutes: 1, at: north(200), incident: 5)]
        XCTAssertEqual(matches(group), [:])
        // Close to the second report, but too far from the first.
        XCTAssertEqual(matches(group + [report(3, minutes: 2, at: north(400))]), [:])
        XCTAssertEqual(matches(group + [report(3, minutes: 2, at: north(100))]), [1: [3], 2: [3], 3: [1]])
        // Saying it's different from any one of them is enough.
        XCTAssertEqual(matches(group + [report(3, minutes: 2)], apart: [.init(report(3).key, report(2).key)]), [:])
    }

    private func add(_ store: Store, _ packet: UInt32) throws {
        _ = try store.save(from: 1, packet: packet, channel: "DSM", text: "#FIRE x", at: now, radioSigned: false)
        try store.add(Report(from: 1, packet: packet, tag: "FIRE", details: "x", text: "#FIRE x", observedAt: now,
                             source: .unsigned, placement: .placed(here), saidHere: false))
    }

    private func find(_ store: Store, _ packet: UInt32) throws -> Report {
        try XCTUnwrap(store.reports().first { $0.packet == packet })
    }

    func testGroupingChangesNothingElse() throws {
        let store = try Store(url: nil)
        for packet in 1...4 as ClosedRange<UInt32> { try add(store, packet) }
        try store.group(find(store, 1), find(store, 2))
        try store.group(find(store, 3), find(store, 4))
        XCTAssertNotEqual(try find(store, 1).incident, try find(store, 3).incident)
        try store.decide(find(store, 1), .verified, note: "saw it")
        try store.group(find(store, 2), find(store, 3)) // joins both groups
        XCTAssertEqual(Set(try store.reports().map(\.incident)).count, 1)
        XCTAssertEqual(try store.reports().filter { $0.verdict != nil }.map(\.packet), [1])
        XCTAssertEqual(try find(store, 2).note, "")

        try store.ungroup(find(store, 1))
        XCTAssertNil(try find(store, 1).incident)
        XCTAssertEqual(try find(store, 1).verdict, .verified)
        XCTAssertNotNil(try find(store, 2).incident)
        // It isn't suggested again for the group it left.
        XCTAssertTrue(Grouping.suggestions(try store.reports(), apart: try store.apart()).isEmpty)
    }

    func testAGroupOfOneIsNoGroup() throws {
        let store = try Store(url: nil)
        try add(store, 1)
        try add(store, 2)
        try store.group(find(store, 1), find(store, 2))
        try store.ungroup(find(store, 1))
        XCTAssertNil(try find(store, 2).incident)
    }

    func testAnswersSurviveARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let store = try Store(url: url)
            for packet in 1...3 as ClosedRange<UInt32> { try add(store, packet) }
            try store.group(find(store, 1), find(store, 2))
            try store.notSame(find(store, 3), find(store, 1))
        }
        let store = try Store(url: url)
        XCTAssertNotNil(try find(store, 1).incident)
        XCTAssertEqual(try find(store, 1).incident, try find(store, 2).incident)
        XCTAssertTrue(Grouping.suggestions(try store.reports(), apart: try store.apart()).isEmpty)
    }

    func testDeletingAnUnsentReportLeavesNoGroupBehind() throws {
        let store = try Store(url: nil)
        try add(store, 1)
        try add(store, 7)
        let id = try store.addOutgoing(kind: .report, channel: "DSM", publicOK: true, packet: 7, text: "#FIRE x", at: now)
        var item = try XCTUnwrap(store.outgoing().first { $0.id == id })
        item.from = 1
        item.state = .failed
        try store.update(item)
        try store.group(find(store, 1), find(store, 7))
        try store.notSame(find(store, 1), find(store, 7)) // means nothing while they're grouped
        XCTAssertTrue(try store.apart().isEmpty)
        try store.ungroup(find(store, 7))
        XCTAssertFalse(try store.apart().isEmpty)
        try store.group(find(store, 1), find(store, 7))
        try store.remove(item)
        XCTAssertTrue(try store.apart().isEmpty)
        try add(store, 7)
        XCTAssertNil(try find(store, 7).incident)
    }

    func testThousandsOfReports() {
        let reports = (1...5000).map { report(Int64($0), minutes: Double($0) / 10, at: north(Double($0 % 500) * 400)) }
        let start = Date()
        _ = Grouping.suggestions(reports, apart: [])
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
