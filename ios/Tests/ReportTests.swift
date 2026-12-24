import XCTest
@testable import DecentralIA

/// Uses a small made-up street grid, so refreshing the real map can't break these.
final class ReportTests: XCTestCase {
    static let streets = try! StreetIndex(json: Data("""
        {"streets":["6th Avenue","University Avenue","East 6th Street","East University Avenue","Grand Avenue","6th Street",
        "Martin Luther King Junior Parkway","Southeast 14th Street","North Street"],
        "crossings":[[0,1,4160000,-9362500],[2,3,4160000,-9360700],[0,4,4158700,-9362500],[4,5,4157000,-9370900],
        [1,6,4160000,-9364500],[4,7,4159000,-9359900],[4,8,4159100,-9361100],[1,5,4160000,-9388500]]}
        """.utf8))
    let parser = ReportParser(streets: streets)

    private func crossing(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> [Coordinate]? {
        guard case .crossing(_, _, let places)? = parser.parse(text)?.location else { return nil }
        return places
    }

    func testCrossingPrefersStreetsWithoutADirection() {
        XCTAssertEqual(crossing("#FIRE 6th Ave & University"), [Coordinate(latitude: 41.6, longitude: -93.625)])
        XCTAssertEqual(crossing("#FIRE E 6th St and E University Ave"), [Coordinate(latitude: 41.6, longitude: -93.607)])
    }

    func testCrossingSpellings() {
        for text in ["#fire Sixth Ave / university", "#Fire: 6th Ave. & University Ave.", "#FIRE 6TH AVE@UNIVERSITY", "#fire university and 6th av"] {
            XCTAssertEqual(crossing(text)?.count, 1, text)
        }
        XCTAssertEqual(crossing("#ROAD MLK & University")?.count, 1)
        XCTAssertEqual(crossing("#ROAD 14th & Grand")?.count, 1)
        XCTAssertEqual(crossing("#ROAD North St & Grand")?.count, 1)
    }

    func testTwoPossiblePlacesStayAmbiguous() { XCTAssertEqual(crossing("#FIRE 6th & Grand")?.count, 2) }

    func testDetailsAroundTheLocation() {
        XCTAssertEqual(parser.parse("#FIRE garage on fire at 6th & University, spreading")?.details, "garage on fire spreading")
        XCTAssertEqual(parser.parse("#ROAD 41.5868,-93.6250 bridge closed")?.details, "bridge closed")
        XCTAssertEqual(parser.parse("#POWER HERE lines down")?.details, "lines down")
    }

    func testCoordinates() {
        XCTAssertEqual(parser.parse("#FIRE 41.600,-93.625")?.location, .coordinate(Coordinate(latitude: 41.6, longitude: -93.625)))
        XCTAssertEqual(parser.parse("#FIRE 141.600,-93.625")?.location, .unclear)
        XCTAssertEqual(parser.parse("#FIRE 41.600,-193.625")?.location, .unclear)
    }

    func testChatIsNotAReport() {
        for text in ["I can confirm that fire", "#fire", "#lunch anyone?", "#FIRE", "Fire at 6th & University", "", "#", "see #fire at 6th & University"] {
            XCTAssertNil(parser.parse(text), text)
        }
    }

    func testUnknownTagWithAClearPlaceIsAReport() {
        let report = parser.parse("#SINKHOLE 6th & University")
        XCTAssertEqual(report?.category, .other)
        XCTAssertEqual(report?.tag, "SINKHOLE")
    }

    func testUnclearPlacesAndBareSOSAreKept() {
        XCTAssertEqual(parser.parse("#FIRE ON UNIVERSITY")?.location, .unclear)
        XCTAssertEqual(parser.parse("#SOS")?.category, .sos)
    }
}

final class InboxTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let t: UInt32 = 1_800_000_000
    private let channel = RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true)
    private var store: Store!
    private var inbox: Inbox!

    override func setUpWithError() throws {
        store = try Store(url: nil)
        inbox = Inbox(store: store, streets: ReportTests.streets)
    }

    @discardableResult private func hear(_ data: Data, now: Date? = nil) throws -> Bool {
        guard case .packet(let packet) = try FromRadio(data) else { XCTFail("not a packet"); return false }
        return try inbox.receive(packet, channel: channel, now: now ?? self.now)
    }

    func testOneTransmissionHeardTwiceIsOneReport() throws {
        XCTAssertTrue(try hear(Sample.text("#FIRE 6th & University", from: 5, id: 9, at: t)))
        XCTAssertFalse(try hear(Sample.text("#FIRE 6th & University", from: 5, id: 9, at: t)))
        XCTAssertEqual(try store.reports().count, 1)
        // Someone else reporting the same thing is a separate observation, even with the same packet number.
        try hear(Sample.text("#FIRE 6th & University", from: 6, id: 9, at: t))
        XCTAssertEqual(try store.reports().count, 2)
    }

    func testOtherChannelsDirectMessagesAndReactionsAreIgnored() throws {
        try hear(Sample.text("#FIRE 6th & University", from: 5, id: 1, at: t, channel: 0))
        try hear(Sample.text("#FIRE 6th & University", from: 5, id: 2, at: t, to: 77))
        try hear(Sample.text("#FIRE 6th & University", from: 5, id: 3, at: t, emoji: 1))
        XCTAssertEqual(try store.messageCount(), 0)
    }

    func testChatIsSavedWithoutAReport() throws {
        try hear(Sample.text("I can confirm that fire", from: 5, id: 1, at: t))
        XCTAssertEqual(try store.messageCount(), 1)
        XCTAssertTrue(try store.reports().isEmpty)
    }

    func testAmbiguousCrossingWaitsForReview() throws {
        try hear(Sample.text("#FIRE 6th & Grand", from: 5, id: 1, at: t))
        XCTAssertEqual(try store.reports().first?.placement, .needsReview("6th and Grand cross in 2 places"))
    }

    func testSameCornerInAnotherTownIsNotedOnTheReport() throws {
        try hear(Sample.text("#FIRE 6th & University", from: 5, id: 1, at: t))
        try hear(Sample.text("#FIRE 6th Ave & University", from: 5, id: 2, at: t))
        let reports = try store.reports().sorted { $0.id < $1.id }
        XCTAssertEqual(reports.map(\.coordinate), Array(repeating: Coordinate(latitude: 41.6, longitude: -93.625), count: 2))
        XCTAssertNotNil(reports[0].placeNote)
        XCTAssertNil(reports[1].placeNote)
    }

    func testHereUsesOnlyAFreshPrecisePosition() throws {
        try hear(Sample.position(5, 41.6, -93.6, at: t - 30))
        try hear(Sample.text("#FIRE HERE", from: 5, id: 1, at: t))
        XCTAssertEqual(try store.reports().first?.coordinate, Coordinate(latitude: 41.6, longitude: -93.6))

        try hear(Sample.position(6, 41.6, -93.6, at: t - 61))
        try hear(Sample.text("#FIRE HERE", from: 6, id: 1, at: t))
        try hear(Sample.position(7, 41.6, -93.6, at: t - 5, bits: 13))
        try hear(Sample.text("#FIRE HERE", from: 7, id: 1, at: t))
        try hear(Sample.position(8, 41.6, -93.6, at: t - 5, bits: 0))
        try hear(Sample.text("#FIRE HERE", from: 8, id: 1, at: t))
        try hear(Sample.text("#FIRE HERE", from: 9, id: 1, at: t))
        XCTAssertEqual(try store.reports().filter { $0.coordinate == nil }.count, 4)
    }

    func testPositionArrivingJustAfterHerePlacesIt() throws {
        try hear(Sample.text("#FIRE HERE", from: 5, id: 1, at: t))
        XCTAssertNil(try store.reports().first?.coordinate)
        try hear(Sample.position(6, 41.6, -93.6, at: t + 10), now: now + 10) // a different radio
        XCTAssertNil(try store.reports().first?.coordinate)
        XCTAssertTrue(try hear(Sample.position(5, 41.6, -93.6, at: t + 10), now: now + 10))
        XCTAssertNotNil(try store.reports().first?.coordinate)
    }

    func testTimesAndSignatures() throws {
        try hear(Sample.text("#FIRE 41.60,-93.62", from: 5, id: 1, at: t - 3600, signed: true)) // held by the radio while we were away
        try hear(Sample.text("#FIRE 41.60,-93.62", from: 5, id: 2, at: 0)) // a radio with no clock
        let reports = try store.reports()
        XCTAssertEqual(reports.map(\.observedAt), [now, now - 3600])
        XCTAssertEqual(reports.map(\.source), [.unsigned, .radioSigned])
    }

    func testReportsSurviveARestart() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + s) } }
        store = try Store(url: file)
        inbox = Inbox(store: store, streets: ReportTests.streets)
        try hear(Sample.text("#FIRE 6th & University", from: 5, id: 1, at: t))
        try hear(Sample.text("#FIRE ON UNIVERSITY", from: 5, id: 2, at: t))
        let before = try store.reports()
        store = nil
        inbox = nil
        XCTAssertEqual(try Store(url: file).reports(), before)
        XCTAssertEqual(before.count, 2)
    }
}

final class RadioMessageTests: XCTestCase {
    func testNegativeCoordinatesAndPrecision() throws {
        guard case .packet(let packet) = try FromRadio(Sample.position(5, 41.5868, -93.625, at: 1_800_000_000, bits: 16)),
              let position = try NodePosition(packet.payload) else { return XCTFail() }
        XCTAssertEqual(position.coordinate.longitude, -93.625, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(position.uncertainty), 365, accuracy: 5)
    }

    func testChannelPrivacy() throws {
        guard case .channel(let open) = try FromRadio(Sample.channel(0, "", primary: true, key: Data([1]))),
              case .channel(let own) = try FromRadio(Sample.channel(1, "DSM", primary: false, key: Data(repeating: 1, count: 32)))
        else { return XCTFail() }
        XCTAssertFalse(open.isPrivate)
        XCTAssertTrue(own.isPrivate)
        XCTAssertEqual(own.title, "DSM")
    }

    func testUnknownFieldsAreSkipped() throws {
        var w = ProtoWriter()
        w.string(400, "from the future")
        w.varint(7, 42)
        guard case .configComplete(42) = try FromRadio(w.data) else { return XCTFail() }
    }

    func testDamagedMessagesThrowInsteadOfCrashing() {
        let good = Sample.text("#FIRE 6th & University", from: 5, id: 9, at: 1)
        for length in 1..<good.count { XCTAssertThrowsError(try FromRadio(good.prefix(length)), "\(length)") }
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<5_000 { _ = try? FromRadio(Data((0..<40).map { _ in UInt8.random(in: 0...255, using: &generator) })) }
    }
}

final class FrameReaderTests: XCTestCase {
    func testMessagesSplitAnywhereAreJoined() {
        let messages = [Data([1, 2, 3]), Data(), Data(repeating: 0x94, count: 512)]
        let stream = Data("boot log".utf8) + messages.map(FrameReader.frame).reduce(Data(), +)
        for size in [1, 2, 3, 5, 7, 600] {
            var reader = FrameReader()
            var got: [Data] = []
            for start in stride(from: 0, to: stream.count, by: size) {
                got += reader.add(stream.subdata(in: start..<min(start + size, stream.count)))
            }
            XCTAssertEqual(got, messages, "\(size)")
        }
    }

    func testImpossibleLengthIsSkipped() {
        var reader = FrameReader()
        XCTAssertEqual(reader.add(Data([0x94, 0xC3, 0xFF, 0xFF]) + FrameReader.frame(Data([7]))), [Data([7])])
    }

    func testAddresses() {
        XCTAssertNotNil(NetworkRadio.endpoint("host:192.168.1.20"))
        XCTAssertNotNil(NetworkRadio.endpoint("host:mac.local:4500"))
        for bad in ["host:", "host: ", "host:a:b", "host::4403", "host:a:0"] { XCTAssertNil(NetworkRadio.endpoint(bad), bad) }
    }
}

/// The examples both apps must agree on. The desktop app can run the same file.
final class SharedExampleTests: XCTestCase {
    private struct Example: Decodable {
        var text: String
        var kind: String
        var tag: String?
        var place: [Double]?
        var details: String?
    }

    func testExamples() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "examples", withExtension: "json"))
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(examples.count, 10)
        let parser = ReportParser(streets: try StreetIndex(json: Data(contentsOf: XCTUnwrap(MapPackage.url("streets.json")))))
        for example in examples {
            let report = parser.parse(example.text)
            XCTAssertEqual(report == nil ? "chat" : "report", example.kind, example.text)
            if let tag = example.tag { XCTAssertEqual(report?.tag.uppercased(), tag, example.text) }
            if let details = example.details { XCTAssertEqual(report?.details, details, example.text) }
            var place: Coordinate?
            if case .coordinate(let c)? = report?.location { place = c }
            if case .crossing(_, _, let all)? = report?.location, all.count == 1 { place = all[0] }
            if let expected = example.place {
                let distance = place?.distance(to: Coordinate(latitude: expected[0], longitude: expected[1])) ?? .infinity
                XCTAssertLessThan(distance, 50, example.text)
            } else {
                XCTAssertNil(place, example.text)
            }
        }
    }
}

/// Checks the map that ships in the app.
final class MapPackageTests: XCTestCase {
    func testTheRealStreetIndexFindsKnownCorners() throws {
        let streets = try StreetIndex(json: Data(contentsOf: XCTUnwrap(MapPackage.url("streets.json"))))
        // The same names also cross far to the west, so only one may be in the home area.
        let places = streets.places(where: "6th", crosses: "University").filter(HomeArea.desMoines.contains)
        XCTAssertEqual(places.count, 1)
        XCTAssertLessThan(try XCTUnwrap(places.first).distance(to: Coordinate(latitude: 41.6003, longitude: -93.6256)), 250)
        XCTAssertEqual(streets.places(where: "42nd St", crosses: "Ingersoll Ave").count, 1)
    }

    func testStylePointsOnlyAtThisPhone() throws {
        let style = try String(contentsOf: MapPackage.style(), encoding: .utf8)
        XCTAssertFalse(style.contains("http"))
        XCTAssertFalse(style.contains("{tiles}"))
        XCTAssertFalse(style.contains("{fonts}"))
    }
}
