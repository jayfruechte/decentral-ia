import Compression
import Foundation
import SQLite3

/// A map someone added, such as another county. See tools/map/README.md for the file.
struct AddedMap: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// West, south, east, north.
    var bounds: [Double]
    var center: [Double]
    /// When the map data was current, as the file says it.
    var date: String
    var bytes: Int
    /// Its tiles. A new name every time, so the map library never keeps reading an older copy.
    var file: String

    var middle: Coordinate { Coordinate(latitude: center[1], longitude: center[0]) }
    var home: HomeArea { HomeArea(center: middle, radius: HomeArea.desMoines.radius) }
    var day: String? { (try? Date(date, strategy: .iso8601)).map { $0.formatted(date: .abbreviated, time: .omitted) } }

    func contains(_ place: Coordinate, slack: Double = 0) -> Bool {
        (bounds[1] - slack...bounds[3] + slack).contains(place.latitude) && (bounds[0] - slack...bounds[2] + slack).contains(place.longitude)
    }
}

/// Added maps on this phone. Files come from other people, so each is checked piece by piece and copied into a new
/// file made here. The map library never opens the original.
struct MapLibrary {
    enum Problem: LocalizedError {
        case notAMap, newer, damaged, tooBig, alreadyIncluded

        var errorDescription: String? {
            switch self {
            case .notAMap: "This isn't a Decentral IA map."
            case .newer: "This map needs a newer version of the app."
            case .damaged: "This map is damaged or incomplete. Nothing was added."
            case .tooBig: "This map is too big. Maps should cover about one county."
            case .alreadyIncluded: "The Des Moines area is already in the app."
            }
        }
    }

    static let maxBytes = 200_000_000
    private static let maxTile = 1_000_000, maxTiles = 60_000, maxText = 40_000_000

    var folder = URL.libraryDirectory.appending(path: "Maps")

    func tiles(_ map: AddedMap) -> URL { folder.appending(path: map.id).appending(path: map.file) }
    func streets(_ map: AddedMap) throws -> StreetIndex {
        try StreetIndex(json: Data(contentsOf: folder.appending(path: map.id).appending(path: "streets.json")))
    }
    func places(_ map: AddedMap) -> UsefulPlaces {
        (try? Data(contentsOf: folder.appending(path: map.id).appending(path: "useful.json"))).flatMap { try? UsefulPlaces(json: $0) } ?? UsefulPlaces()
    }

    /// Radios a public list showed there when the map was made.
    func known(_ map: AddedMap) -> [KnownAntenna] {
        (try? Data(contentsOf: folder.appending(path: map.id).appending(path: "antennas.json"))).flatMap { try? KnownAntenna.list(json: $0, on: map) } ?? []
    }

    /// Where the map starts: home.
    static func start() -> Coordinate {
        let home = UserDefaults.standard.string(forKey: "homeMap")
        return home.flatMap { id in MapLibrary().all().first { $0.id == id } }?.middle ?? Coordinate(latitude: 41.595, longitude: -93.63)
    }

    /// In the order of their names. One that can't be read is left out.
    func all() -> [AddedMap] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in
            guard !name.hasPrefix("."), let data = try? Data(contentsOf: folder.appending(path: name).appending(path: "map.json")),
                  let map = try? JSONDecoder().decode(AddedMap.self, from: data), map.id == name else { return nil }
            return map
        }.sorted { $0.name < $1.name }
    }

    func delete(_ map: AddedMap) throws { try FileManager.default.removeItem(at: folder.appending(path: map.id)) }

    /// Checks a file and adds it, replacing an earlier copy of the same map. Slow, so call it off the main thread.
    func add(_ file: URL) throws -> AddedMap {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw Problem.notAMap }
        guard size <= Self.maxBytes else { throw Problem.tooBig }
        let source = try Database(reading: file)
        // Real tables only: a view could run anything when it's read.
        for table in ["metadata", "tiles", "files"] {
            guard try source.rows("SELECT type FROM sqlite_master WHERE name = ?", [table], { $0.text(0) }) == ["table"] else { throw Problem.notAMap }
        }
        var facts: [String: String] = [:]
        for (name, value) in try source.rows("SELECT name, value FROM metadata LIMIT 50", [], { ($0.text(0), $0.text(1)) }) {
            if let name, let value { facts[name] = value }
        }
        guard let version = facts["dia_version"].flatMap({ Int($0) }) else { throw Problem.notAMap }
        guard version == 1 else { throw Problem.newer }
        func numbers(_ key: String) -> [Double] { (facts[key] ?? "").split(separator: ",").compactMap { Double($0) }.filter(\.isFinite) }
        let bounds = numbers("bounds"), center = Array(numbers("center").prefix(2))
        guard let id = facts["dia_id"], id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil,
              let name = facts["name"]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count <= 60,
              !name.contains(where: \.isNewline), facts["format"] == "pbf", let date = facts["dia_date"], date.count < 40,
              bounds.count == 4, center.count == 2, Coordinate(checking: bounds[1], bounds[0]) != nil, Coordinate(checking: bounds[3], bounds[2]) != nil,
              bounds[0] < bounds[2], bounds[1] < bounds[3], abs(bounds[1]) < 85, abs(bounds[3]) < 85 else { throw Problem.damaged }
        guard bounds[2] - bounds[0] <= 3, bounds[3] - bounds[1] <= 3 else { throw Problem.tooBig }
        guard id != "desmoines" else { throw Problem.alreadyIncluded }
        var map = AddedMap(id: id, name: name, bounds: bounds, center: center, date: date, bytes: 0, file: UUID().uuidString + ".mbtiles")
        guard map.contains(map.middle) else { throw Problem.damaged }

        let new = folder.appending(path: ".new-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: new) }

        // Street names and places, read the same way they'll be used later.
        for name in ["streets.json", "useful.json"] {
            guard let packed = try source.rows("SELECT data FROM files WHERE name = ? AND length(data) < \(Self.maxText)", [name], { $0.data(0) }).first ?? nil,
                  let json = Self.inflate(packed.dropFirst(2), limit: Self.maxText) else { throw Problem.damaged }
            if name == "streets.json" {
                guard let index = try? StreetIndex(json: json), index.crossingPlaces.allSatisfy({ map.contains($0, slack: 0.1) }) else { throw Problem.damaged }
            } else {
                guard let places = try? UsefulPlaces(json: json), places.places.count <= 5000,
                      places.places.allSatisfy({ map.contains($0.coordinate, slack: 0.1) && ($0.name ?? "").count <= 200
                          && ($0.address ?? "").count <= 200 && ($0.phone ?? "").count <= 40 }) else { throw Problem.damaged }
            }
            try json.write(to: new.appending(path: name))
        }

        // Optional, but if it's there it has to be right.
        if let row = try source.rows("SELECT CASE WHEN length(data) < \(Self.maxText) THEN data END FROM files WHERE name = 'antennas.json'", [], { $0.data(0) }).first {
            guard let row, let json = Self.inflate(row.dropFirst(2), limit: Self.maxText), (try? KnownAntenna.list(json: json, on: map)) != nil else { throw Problem.damaged }
            try json.write(to: new.appending(path: "antennas.json"))
        }

        let tiles = new.appending(path: map.file), copy = try Database(creating: tiles)
        try copy.run("CREATE TABLE metadata(name TEXT, value TEXT)")
        try copy.run("CREATE TABLE tiles(zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB)")
        try copy.run("CREATE UNIQUE INDEX tile_index ON tiles(zoom_level, tile_column, tile_row)")
        for (name, value) in ["name": id, "format": "pbf", "minzoom": "8", "maxzoom": "14", "attribution": "© OpenStreetMap contributors",
                              "bounds": bounds.map { "\($0)" }.joined(separator: ","), "center": "\(center[0]),\(center[1]),12"] {
            try copy.run("INSERT INTO metadata VALUES(?,?)", [name, value])
        }
        var count = 0
        try copy.run("BEGIN")
        try source.each("SELECT zoom_level, tile_column, tile_row, CASE WHEN length(tile_data) <= \(Self.maxTile) THEN tile_data END FROM tiles") { row in
            let (z, x, y) = (row.int(0), row.int(1), row.int(2))
            count += 1
            guard count <= Self.maxTiles else { throw Problem.tooBig }
            guard (8...14).contains(z), (0..<(1 << z)).contains(x), (0..<(1 << z)).contains(y), let tile = row.data(3),
                  // Plain gzip with no extras, that opens to a sensible size.
                  tile.count > 18, Array(tile.prefix(4)) == [0x1f, 0x8b, 8, 0], Self.inflate(tile.dropFirst(10), limit: 8_000_000) != nil
            else { throw Problem.damaged }
            try copy.run("INSERT INTO tiles VALUES(?,?,?,?)", [z, x, y, tile])
        }
        try copy.run("COMMIT")
        guard count > 0 else { throw Problem.damaged }
        copy.close()

        map.bytes = try tiles.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try JSONEncoder().encode(map).write(to: new.appending(path: "map.json"))
        let place = folder.appending(path: id)
        if FileManager.default.fileExists(atPath: place.path) {
            _ = try FileManager.default.replaceItemAt(place, withItemAt: new)
        } else {
            try FileManager.default.moveItem(at: new, to: place)
        }
        return map
    }

    /// Opens deflated data, or nil if it's damaged or would come out bigger than `limit`.
    static func inflate(_ packed: Data, limit: Int) -> Data? {
        var done = false, result = Data()
        do {
            let filter = try OutputFilter(.decompress, using: .zlib) { (piece: Data?) in
                guard let piece else { return done = true }
                guard result.count + piece.count <= limit else { throw Problem.tooBig }
                result.append(piece)
            }
            // In small steps, so something that would swell enormously is stopped early.
            var rest = Data(packed)[...]
            while !rest.isEmpty {
                try filter.write(rest.prefix(4096))
                rest = rest.dropFirst(4096)
            }
            try filter.finalize()
        } catch { return nil }
        return done && !result.isEmpty ? result : nil
    }
}

/// Just enough SQLite to read a stranger's file and write a new one.
private final class Database {
    private var db: OpaquePointer?

    init(reading file: URL) throws {
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw MapLibrary.Problem.notAMap }
        try run("PRAGMA trusted_schema = OFF")
        try run("PRAGMA cell_size_check = ON")
        try run("PRAGMA mmap_size = 0")
    }

    init(creating file: URL) throws {
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    deinit { close() }
    func close() {
        sqlite3_close(db)
        db = nil
    }

    struct Row {
        fileprivate var statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_type(statement, i) == SQLITE_INTEGER ? sqlite3_column_int64(statement, i) : -1 }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func data(_ i: Int32) -> Data? {
            guard sqlite3_column_type(statement, i) == SQLITE_BLOB, let bytes = sqlite3_column_blob(statement, i) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
    }

    func each(_ sql: String, _ values: [Any] = [], _ read: (Row) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw MapLibrary.Problem.notAMap }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            switch value {
            case let v as Int64: sqlite3_bind_int64(statement, n, v)
            case let v as String: sqlite3_bind_text(statement, n, v, -1, copy)
            case let v as Data: _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, n, $0.baseAddress, Int32($0.count), copy) }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try read(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw MapLibrary.Problem.damaged
            }
        }
    }

    func rows<T>(_ sql: String, _ values: [Any] = [], _ read: (Row) -> T) throws -> [T] {
        var result: [T] = []
        try each(sql, values) { result.append(read($0)) }
        return result
    }

    func run(_ sql: String, _ values: [Any] = []) throws { try each(sql, values) { _ in } }
}
