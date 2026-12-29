import SQLite3
import XCTest
@testable import DecentralIA

final class AddedMapTests: XCTestCase {
    private var folder: URL!
    private var library: MapLibrary!
    private var file: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "maps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = MapLibrary(folder: folder.appending(path: "Maps With Space"))
        file = folder.appending(path: "story.diamap")
        try FileManager.default.copyItem(at: XCTUnwrap(Bundle(for: Self.self).url(forResource: "story-county", withExtension: "diamap")), to: file)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A copy of the real map with something done to it.
    private func changed(_ sql: String, line: UInt = #line) throws -> URL {
        let copy = folder.appending(path: UUID().uuidString + ".diamap")
        try FileManager.default.copyItem(at: file, to: copy)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(copy.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)), line: line)
        sqlite3_close(db)
        return copy
    }

    func testAddsUpdatesAndDeletes() throws {
        XCTAssertTrue(library.all().isEmpty)
        let map = try library.add(file)
        XCTAssertEqual(map.name, "Ames and Story County")
        XCTAssertNotNil(map.day)
        XCTAssertEqual(library.all(), [map])
        XCTAssertGreaterThan(library.places(map).places.count, 10)
        XCTAssertEqual(try library.streets(map).places(where: "Lincoln Way", crosses: "Duff Ave").count, 1)
        // Again: replaced, not doubled, and under a new file name.
        let again = try library.add(file)
        XCTAssertEqual(library.all(), [again])
        XCTAssertNotEqual(again.file, map.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.tiles(map).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.tiles(again).path))
        try library.delete(again)
        XCTAssertTrue(library.all().isEmpty)
    }

    func testRefusesBadFilesAndKeepsWhatWasThere() throws {
        let good = try library.add(file)
        struct Cases: Decodable {
            struct Case: Decodable { var name: String, sql: String, accept: Bool }
            var cases: [Case]
        }
        let shared = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "cases", withExtension: "json"))))
        XCTAssertGreaterThan(shared.cases.count, 25)
        for item in shared.cases {
            // Good ones go in a library of their own, so this one shows whether a bad file touched what was there.
            let file = try changed(item.sql)
            if item.accept {
                XCTAssertNoThrow(try MapLibrary(folder: folder.appending(path: UUID().uuidString)).add(file), item.name)
            } else {
                XCTAssertThrowsError(try library.add(file), item.name)
                XCTAssertEqual(library.all(), [good], item.name)
            }
        }
        let text = folder.appending(path: "x.diamap")
        try Data("not a map".utf8).write(to: text)
        XCTAssertThrowsError(try library.add(text))
        try Data(contentsOf: file).prefix(300_000).write(to: text)
        XCTAssertThrowsError(try library.add(text))
        XCTAssertEqual(library.all(), [good])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.folder.path), ["story-county"], "Nothing half-made is left")
    }

    func testStopsDataThatSwells() throws {
        let zeros = Data(count: 20_000_000)
        let packed = try (zeros as NSData).compressed(using: .zlib) as Data
        XCTAssertLessThan(packed.count, 100_000)
        XCTAssertNil(MapLibrary.inflate(packed, limit: 8_000_000))
        XCTAssertEqual(MapLibrary.inflate(packed, limit: 20_000_000)?.count, 20_000_000)
        XCTAssertNil(MapLibrary.inflate(packed.prefix(packed.count / 2), limit: 20_000_000))
    }

    /// Adding a map may make a corner less certain. It never pins one in another town.
    func testAddedMapsNeverPinElsewhere() throws {
        let store = try Store(url: nil), inbox = Inbox(store: store, streets: ReportTests.streets)
        let ames = try StreetIndex(json: Data("""
            {"streets":["6th Avenue","University Avenue","Duff Avenue","Lincoln Way","East 6th Street","East University Avenue"],
            "crossings":[[0,1,4202000,-9364000],[2,3,4202300,-9361000]]}
            """.utf8))
        var packet: UInt32 = 0
        func hear(_ text: String) throws -> Report {
            packet += 1
            var heard = MeshPacket()
            (heard.from, heard.to, heard.channel, heard.id, heard.port, heard.payload) = (5, MeshPacket.broadcast, 1, packet, 1, Data(text.utf8))
            _ = try inbox.receive(heard, channel: RadioChannel(index: 1, name: "DSM", isPrimary: false, isPrivate: true))
            return try XCTUnwrap(store.reports().first { $0.packet == packet })
        }
        XCTAssertNil(try hear("#ROAD Duff & Lincoln Way").coordinate, "Unknown before")
        XCTAssertNotNil(try hear("#ROAD MLK & University").coordinate)
        inbox.use(home: .desMoines, streets: ReportTests.streets, others: [("Ames", ames)])
        XCTAssertEqual(try hear("#FIRE 6th & University").coordinate?.latitude, 41.6, "Home still wins")
        XCTAssertEqual(try hear("#FIRE MLK & University").coordinate?.latitude, 41.6, "Only at home")
        let away = try hear("#ROAD Duff & Lincoln Way flooded")
        XCTAssertNil(away.coordinate, "Only in Ames, so a person decides")
        XCTAssertEqual(away.details, "flooded")
        // Living in Ames turns it around.
        inbox.use(home: HomeArea(center: Coordinate(latitude: 42.03, longitude: -93.62), radius: 10_000), streets: ames, others: [("Des Moines", ReportTests.streets)])
        XCTAssertEqual(try hear("#ROAD Duff & Lincoln Way").coordinate?.latitude, 42.023)
        XCTAssertEqual(try hear("#FIRE 6th & University").coordinate?.latitude, 42.02)
        XCTAssertNil(try hear("#FIRE MLK & University").coordinate)
    }

    func testKnownAntennasComeWithAMap() throws {
        struct Cases: Decodable {
            struct Case: Decodable { var name: String, sql: String }
            var cases: [Case]
        }
        let shared = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "cases", withExtension: "json"))))
        XCTAssertTrue(library.known(try library.add(file)).isEmpty, "Most maps have none")
        let map = try library.add(changed(XCTUnwrap(shared.cases.first { $0.name == "known antennas" }).sql))
        let known = library.known(map)
        XCTAssertEqual(known.map(\.title), ["Example relay", "Radio !00000001"])
        XCTAssertEqual(known[0].source, "example.org")
        XCTAssertEqual(known[0].accuracy, "Approximate, within about 0.91 mi")
        XCTAssertEqual(known[1].accuracy, "It doesn't say how exact this is")
        XCTAssertEqual(known[0].relay, true)
        // A newer list wins, and the closest comes first.
        var newer = known[0]
        (newer.date, newer.lat) = ("2027-01-01T00:00:00Z", 42.1)
        let all = KnownAntenna.merge([[newer], known])
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.first { $0.id == newer.id }?.lat, 42.1)
        XCTAssertEqual(KnownAntenna.nearest(all, to: newer.coordinate).first?.antenna.id, newer.id)
        // A copy without a list takes the old one away.
        XCTAssertTrue(library.known(try library.add(file)).isEmpty)
    }

    func testStyleDrawsEveryMapFromThisPhone() throws {
        let map = try library.add(file)
        let style = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: MapPackage.style(library))) as? [String: Any])
        let sources = try XCTUnwrap(style["sources"] as? [String: [String: Any]]), layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
        XCTAssertEqual(sources["map-story-county"]?["url"] as? String, "mbtiles://" + library.tiles(map).path(percentEncoded: false))
        XCTAssertEqual(Set(layers.compactMap { $0["id"] as? String }).count, layers.count)
        XCTAssertEqual(layers.filter { $0["source"] as? String == "map" }.count, layers.filter { $0["source"] as? String == "map-story-county" }.count)
        XCTAssertFalse(try String(contentsOf: MapPackage.style(library), encoding: .utf8).contains("http"))
    }
}
