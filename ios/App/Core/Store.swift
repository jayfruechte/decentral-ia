import Foundation
import SQLite3

struct Report: Identifiable, Equatable {
    enum Placement: Equatable {
        case placed(Coordinate)
        case needsReview(String)
    }
    enum Source: String { case unsigned, radioSigned }

    var id: Int64 = 0
    var from: UInt32
    var packet: UInt32
    var tag: String
    var details: String
    /// Exactly what was sent. Never edited.
    var text: String
    var observedAt: Date
    var source: Source
    var placement: Placement
    var saidHere: Bool
    /// Something to know about how the location was chosen.
    var placeNote: String?
    var senderName = ""

    var category: Category { Category(tag: tag) }
    var coordinate: Coordinate? { if case .placed(let c) = placement { c } else { nil } }
    var title: String { category == .other ? "#\(tag)" : category.title }
}

/// The phone's own database. Messages are kept as received; a report points at the message it came from.
final class Store {
    struct Failure: Error, CustomStringConvertible { var description: String }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Pass nil for a database that lives only in memory.
    init(url: URL?) throws {
        guard sqlite3_open(url?.path ?? ":memory:", &db) == SQLITE_OK else { throw failure }
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA foreign_keys = ON")
        if try rows("PRAGMA user_version", read: { $0.int(0) }).first == 0 {
            try transaction {
                try run("""
                    CREATE TABLE messages(from_node INTEGER, packet INTEGER, channel TEXT, text TEXT, \
                    received_at REAL, radio_signed INTEGER, PRIMARY KEY(from_node, packet))
                    """)
                try run("""
                    CREATE TABLE reports(id INTEGER PRIMARY KEY, from_node INTEGER, packet INTEGER, tag TEXT, details TEXT, \
                    said_here INTEGER, latitude REAL, longitude REAL, review_reason TEXT, place_note TEXT, UNIQUE(from_node, packet), \
                    FOREIGN KEY(from_node, packet) REFERENCES messages(from_node, packet))
                    """)
                try run("CREATE TABLE nodes(number INTEGER PRIMARY KEY, long_name TEXT, short_name TEXT)")
                try run("PRAGMA user_version = 1")
            }
        }
    }

    deinit { sqlite3_close(db) }

    /// Saves a message. False if this exact transmission was already saved.
    func save(from: UInt32, packet: UInt32, channel: String, text: String, at date: Date, radioSigned: Bool) throws -> Bool {
        try run("INSERT OR IGNORE INTO messages VALUES(?,?,?,?,?,?)",
                [Int64(from), Int64(packet), channel, text, date.timeIntervalSince1970, Int64(radioSigned ? 1 : 0)])
        return sqlite3_changes(db) > 0
    }

    func add(_ report: Report) throws {
        var reason: String?
        if case .needsReview(let why) = report.placement { reason = why }
        try run("""
            INSERT OR IGNORE INTO reports(from_node, packet, tag, details, said_here, latitude, longitude, review_reason, place_note) \
            VALUES(?,?,?,?,?,?,?,?,?)
            """, [Int64(report.from), Int64(report.packet), report.tag, report.details, Int64(report.saidHere ? 1 : 0),
                  report.coordinate?.latitude, report.coordinate?.longitude, reason, report.placeNote])
    }

    func place(_ id: Int64, at place: Coordinate) throws {
        try run("UPDATE reports SET latitude = ?, longitude = ?, review_reason = NULL WHERE id = ?",
                [place.latitude, place.longitude, id])
    }

    func reports() throws -> [Report] {
        try rows("""
            SELECT r.id, r.from_node, r.packet, r.tag, r.details, m.text, m.received_at, m.radio_signed, r.said_here, \
            r.latitude, r.longitude, r.review_reason, n.long_name, r.place_note FROM reports r \
            JOIN messages m ON m.from_node = r.from_node AND m.packet = r.packet \
            LEFT JOIN nodes n ON n.number = r.from_node ORDER BY m.received_at DESC, r.id DESC
            """) { row in
            let place: Report.Placement = if let lat = row.double(9), let lon = row.double(10) {
                .placed(Coordinate(latitude: lat, longitude: lon))
            } else {
                .needsReview(row.string(11) ?? "The location isn't clear")
            }
            let from = UInt32(truncatingIfNeeded: row.int(1))
            let name = row.string(12) ?? ""
            return Report(id: row.int(0), from: from, packet: UInt32(truncatingIfNeeded: row.int(2)),
                          tag: row.string(3) ?? "", details: row.string(4) ?? "", text: row.string(5) ?? "",
                          observedAt: Date(timeIntervalSince1970: row.double(6) ?? 0),
                          source: row.int(7) == 1 ? .radioSigned : .unsigned, placement: place,
                          saidHere: row.int(8) == 1, placeNote: row.string(13),
                          senderName: name.isEmpty ? String(format: "!%08x", from) : name)
        }
    }

    func rename(_ node: UInt32, long: String, short: String) throws {
        guard !long.isEmpty else { return }
        try run("INSERT OR REPLACE INTO nodes VALUES(?,?,?)", [Int64(node), long, short])
    }

    func messageCount() throws -> Int { Int(try rows("SELECT COUNT(*) FROM messages") { $0.int(0) }.first ?? 0) }

    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    // MARK: SQLite

    private struct Row {
        let statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func double(_ i: Int32) -> Double? {
            sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : sqlite3_column_double(statement, i)
        }
        func string(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    }

    private var failure: Failure { Failure(description: String(cString: sqlite3_errmsg(db))) }

    private func run(_ sql: String, _ values: [Any?] = []) throws { _ = try rows(sql, values) { _ in } }

    private func rows<T>(_ sql: String, _ values: [Any?] = [], read: (Row) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            switch value {
            case let v as Int64: sqlite3_bind_int64(statement, n, v)
            case let v as Double: sqlite3_bind_double(statement, n, v)
            case let v as String: sqlite3_bind_text(statement, n, v, -1, Self.transient)
            default: sqlite3_bind_null(statement, n)
            }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(read(Row(statement: statement)))
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }
}
