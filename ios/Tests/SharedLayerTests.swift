import CryptoKit
import SQLite3
import XCTest
@testable import DecentralIA

final class SharedLayerTests: XCTestCase {
    private var store: Store!
    private var vectors: [String: Any] = [:]
    private let mine = Curve25519.Signing.PrivateKey()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        store = try Store(url: nil)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shared-layers-vectors", withExtension: "json"))
        vectors = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func list(_ name: String) throws -> [[String: Any]] { try XCTUnwrap(vectors[name] as? [[String: Any]]) }
    private func example(_ name: String) throws -> SharedLayer.Signed {
        let file = try XCTUnwrap(list("accept").first { $0["name"] as? String == name }?["file"] as? String)
        return try SharedLayer.open(Data(file.utf8))
    }

    func testSharedExamples() throws {
        for example in try list("accept") {
            let name = try XCTUnwrap(example["name"] as? String), wanted = try XCTUnwrap(example["content"] as? [String: Any])
            let layer = try SharedLayer.open(Data(XCTUnwrap(example["file"] as? String).utf8)).layer
            let got = try XCTUnwrap(JSONSerialization.jsonObject(with: layer.encoded()) as? NSDictionary)
            XCTAssertEqual(got, wanted as NSDictionary, name)
        }
        let refuse = try list("refuse")
        XCTAssertGreaterThan(refuse.count, 25)
        for example in refuse {
            XCTAssertThrowsError(try SharedLayer.open(Data(XCTUnwrap(example["file"] as? String).utf8)), example["name"] as? String ?? "")
        }
        XCTAssertThrowsError(try SharedLayer.open(Data(count: 2_000_001)))
    }

    func testTooManyPoints() {
        let line = SharedLayer.Item(kind: "line", title: "x", points: (0..<500).map { [41_600_000 + $0, -93_625_000] })
        func layer(_ n: Int) -> SharedLayer {
            SharedLayer(id: Sync.newUID(), revision: 1_800_000_000, name: "x", items: Array(repeating: line, count: n))
        }
        XCTAssertTrue(layer(40).isUsable)
        XCTAssertFalse(layer(41).isUsable)
    }

    func testVersionsReplaceOnlyWhenNewerOrAskedFor() throws {
        let first = try example("note, line and area"), later = try example("later revision")
        let differs = try example("same revision, other content"), other = try example("same layer ID, other key")
        XCTAssertEqual(try store.news(first), .new)
        XCTAssertTrue(try store.layers().isEmpty, "Looking saves nothing")
        try store.add(first)
        XCTAssertEqual(try store.news(first), .same)
        XCTAssertEqual(try store.news(differs), .differs)
        try store.hide(store.layers()[0].id, true)
        XCTAssertEqual(try store.news(later), .update)
        try store.add(later)
        XCTAssertEqual(try store.news(first), .older)
        try store.add(first)
        XCTAssertEqual(try store.layers().map(\.layer), [later.layer])
        XCTAssertTrue(try store.layers()[0].isHidden, "An update stays hidden")
        XCTAssertEqual(try store.news(other), .new, "The same ID from another key is another layer")
        try store.add(other)
        XCTAssertEqual(try store.layers().count, 2)
        try store.remove(HeldLayer.ID(publicKey: later.publicKey, layer: later.layer.id))
        XCTAssertEqual(try store.layers().map(\.layer), [other.layer])
    }

    func testStaysOutOfThePrivateMapAndSync() throws {
        try store.add(try example("note, line and area"))
        XCTAssertTrue(try store.marks().isEmpty)
        XCTAssertTrue(try store.syncState().marks.isEmpty)
        XCTAssertTrue(try store.notes().isEmpty && store.lines().isEmpty && store.reports().isEmpty)
    }

    func testSharesOnlyWhatWasPicked() throws {
        try store.rememberMyKey(mine.publicKey.rawRepresentation)
        let here = Coordinate(latitude: 41.6, longitude: -93.625)
        try store.save(MapNote(place: here, text: "Secret"))
        try store.save(MapLine(name: "Route 🎺", points: [here, Coordinate(latitude: 41.601, longitude: -93.625)]))
        let marks = try store.marks(), route = try XCTUnwrap(marks.first { $0.kind == "line" }).uid
        let made = try store.makeLayer(nil, name: " Party ", picks: [route], key: mine, at: now)
        let signed = try SharedLayer.open(made.file)
        XCTAssertEqual(signed.layer.name, "Party")
        XCTAssertEqual(signed.layer.items, [.init(kind: "line", title: "Route 🎺", points: [[41_600_000, -93_625_000], [41_601_000, -93_625_000]])])
        let content = String(decoding: signed.content, as: UTF8.self)
        for mark in marks { XCTAssertFalse(content.contains(mark.uid)) }
        XCTAssertFalse(content.contains("Secret"))
        XCTAssertEqual(try store.news(signed), .mine)

        let again = try SharedLayer.open(try store.makeLayer(made.id, name: "Party", picks: [route], key: mine, at: now + 60).file)
        XCTAssertEqual(again.content, signed.content, "Nothing changed, so it's the same")
        // Even with the clock set back.
        let renamed = try SharedLayer.open(try store.makeLayer(made.id, name: "Parade", picks: [route], key: mine, at: now - 999).file)
        XCTAssertEqual(renamed.layer.id, made.id)
        XCTAssertEqual(renamed.layer.revision, signed.layer.revision + 1)
        XCTAssertEqual(try store.myLayers().map(\.name), ["Parade"])

        try store.delete(try store.lines()[0])
        XCTAssertEqual(try store.myLayers()[0].picks, [], "A deleted drawing is no longer picked")
        XCTAssertThrowsError(try store.makeLayer(made.id, name: "Parade", picks: [route], key: mine))
        XCTAssertThrowsError(try store.makeLayer(nil, name: "  ", picks: [marks[0].uid], key: mine))
        try store.forgetMyLayer(made.id)
        XCTAssertTrue(try store.myLayers().isEmpty)
    }

    func testAnUpdateKeepsTheOwnersMap() throws {
        let url = URL.temporaryDirectory.appending(path: "layers-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try Store(url: url).save(MapNote(place: Coordinate(latitude: 41.6, longitude: -93.6), text: "Mine"))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE layers; DROP TABLE my_layers; DROP TABLE roles; DROP TABLE organizers; PRAGMA user_version = 13", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = try Store(url: url)
        XCTAssertEqual(try store.notes().map(\.text), ["Mine"])
        try store.add(try example("later revision"))
        XCTAssertEqual(try store.layers().count, 1)
    }

    func testTheMapFitsALayer() throws {
        let layer = try example("note, line and area").layer
        let focus = try XCTUnwrap(SharedLayer.focus(layer.items))
        XCTAssertEqual(focus.place.latitude, 41.6005, accuracy: 0.0001)
        XCTAssertEqual(focus.zoom, 14.9)
        XCTAssertNil(SharedLayer.focus([]))
    }
}
