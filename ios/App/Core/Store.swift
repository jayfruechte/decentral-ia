import CryptoKit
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

    // The owner's decision, kept apart from what was received. It stays on this phone.
    var verdict: Verdict?
    var note = ""
    /// A pin the owner placed or moved. It wins over the received location.
    var movedTo: Coordinate?
    /// When this one report leaves the map, whatever its category does. `.distantFuture` means never.
    var keepUntil: Date?
    /// Reports the owner grouped share a number. Nothing else about them is shared.
    var incident: Int64?
    /// Set when this phone sent the report.
    var delivery: OutgoingState?

    /// Set once a signed companion has checked out against this exact text.
    var signerKey: Data?
    /// When the signer says they saw it, which isn't when it was heard.
    var signedAt: Date?
    var signer: Signer?
    /// The signed report ID. Nil unless the signature has checked out.
    var reportID: String?
    var channel = ""
    /// Other transmissions of this same signed report.
    var repeats: [ReportKey] = []
    var checks = ReportChecks()
    /// It came in a file from someone nearby. This phone's radio never heard it.
    var fromFile = false
    /// What people have added since, oldest first.
    var followUps: [FollowUp.Entry] = []
    /// The owner's name and icon for this tag. The app fills it in; nothing about it is stored with the report.
    var custom: CustomCategory?

    /// The message without the parts meant for software.
    var displayText: String {
        let body = DIA1.split(text).body
        return weatherAlert == nil ? body : WeatherAlert.words(body)
    }
    var category: Category { Category(tag: tag) }
    var receivedCoordinate: Coordinate? { if case .placed(let c) = placement { c } else { nil } }
    var coordinate: Coordinate? { movedTo ?? receivedCoordinate }
    var isMine: Bool { delivery != nil }
    var isDeclined: Bool { verdict == .declined }
    var title: String { custom?.name ?? (category == .other ? "#\(tag)" : category.title) }
}

/// Who signed, as far as this phone's contacts know.
enum Signer: Equatable {
    case me
    case contact(String)
    case unknown
    case revoked(String)
}

struct ContactEntry: Identifiable, Equatable {
    var publicKey: Data
    var callsign: String
    var revoked: Bool
    var id: Data { publicKey }
}

/// The owner's own mark on the map. It's never sent.
struct MapNote: Identifiable, Equatable {
    var id: Int64 = 0
    var place: Coordinate
    var text: String
}

/// A path or area the owner drew and kept. Like a note, it's never sent.
struct MapLine: Identifiable, Equatable {
    var id: Int64 = 0
    var name: String
    var points: [Coordinate]

    /// Miles along the path.
    static func miles(_ points: [Coordinate]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } / 1609.344
    }

    static func length(_ points: [Coordinate]) -> String { length(meters: miles(points) * 1609.344) }

    static func length(meters: Double) -> String {
        let miles = meters / 1609.344
        return miles < 0.1 ? "\(Int((miles * 5280).rounded())) ft" : String(format: "%.2f mi", miles)
    }

    var isArea: Bool { Self.isArea(points) }

    /// "0.42 mi", or for an area "12 acres".
    var size: String {
        if let radius = Drawing.radius(points) { return Self.length(meters: radius) + " radius" }
        return isArea ? Self.area(points) : Self.length(points)
    }

    /// A path that ends where it started encloses an area.
    static func isArea(_ points: [Coordinate]) -> Bool { points.count >= 4 && points.first == points.last }

    static func area(_ points: [Coordinate]) -> String {
        guard !crossesItself(points) else { return "No size: its sides cross" }
        let acres = squareMeters(points) / 4046.856
        if acres < 10 { return String(format: "%.1f acres", acres) }
        return acres < 640 ? "\(Int(acres.rounded())) acres" : String(format: "%.1f sq mi", acres / 640)
    }

    /// Close enough at city scale, like `Coordinate.distance`.
    static func squareMeters(_ points: [Coordinate]) -> Double {
        let flat = flat(points)
        return abs(zip(flat, flat.dropFirst()).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
    }

    static func contains(_ points: [Coordinate], _ place: Coordinate) -> Bool {
        guard isArea(points) else { return false }
        return zip(points, points.dropFirst()).reduce(false) { inside, side in
            let (a, b) = side
            guard (a.latitude > place.latitude) != (b.latitude > place.latitude) else { return inside }
            let crossing = a.longitude + (place.latitude - a.latitude) / (b.latitude - a.latitude) * (b.longitude - a.longitude)
            return place.longitude < crossing ? !inside : inside
        }
    }

    static func crossesItself(_ points: [Coordinate]) -> Bool {
        let sides = Array(zip(flat(points), flat(points).dropFirst()))
        func turn(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double), _ c: (x: Double, y: Double)) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        for i in sides.indices {
            for j in sides.indices where j > i + 1 && !(i == 0 && j == sides.count - 1) { // neighbors share a corner
                let (a, b) = sides[i], (c, d) = sides[j]
                if turn(a, b, c) * turn(a, b, d) < 0, turn(c, d, a) * turn(c, d, b) < 0 { return true }
            }
        }
        return false
    }

    /// Meters east and north of the first point.
    private static func flat(_ points: [Coordinate]) -> [(x: Double, y: Double)] {
        guard let start = points.first else { return [] }
        let east = 111_320 * cos(start.latitude * .pi / 180)
        return points.map { (($0.longitude - start.longitude) * east, ($0.latitude - start.latitude) * 111_320) }
    }
}

/// Accepted means worth acting on, though the owner hasn't checked it. It must never look verified.
enum Verdict: String { case accepted, verified, declined }

/// A message as heard, for the chat screen.
struct HeardMessage: Equatable {
    var from: UInt32
    var packet: UInt32
    var text: String
    var at: Date
    var senderName: String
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
        try migrate()
    }

    /// Each step runs once, in order, and keeps what's already there.
    private func migrate() throws {
        let version = try rows("PRAGMA user_version", read: { $0.int(0) }).first ?? 0
        if version < 1 {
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
        if version < 2 {
            try transaction {
                // Keyed like a transmission, so a repeat of a declined report stays declined.
                try run("""
                    CREATE TABLE decisions(from_node INTEGER, packet INTEGER, verdict TEXT, note TEXT, latitude REAL, \
                    longitude REAL, decided_at REAL, PRIMARY KEY(from_node, packet))
                    """)
                try run("""
                    CREATE TABLE outgoing(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, channel TEXT, public_ok INTEGER, \
                    packet INTEGER, text TEXT, state TEXT, created_at REAL, approved_at REAL, from_node INTEGER)
                    """)
                // Every attempt, so restarting the app can't get around the sending limit.
                try run("CREATE TABLE sends(at REAL)")
                try run("PRAGMA user_version = 2")
            }
        }
        if version < 3 {
            try transaction {
                try run("CREATE TABLE contacts(public_key BLOB PRIMARY KEY, callsign TEXT, revoked INTEGER)")
                // Valid companions, kept because one can arrive before its report.
                try run("CREATE TABLE proofs(from_node INTEGER, channel TEXT, frame BLOB, UNIQUE(from_node, channel, frame))")
                // Which transmissions have been matched with one. The report ID is only trusted from here.
                try run("""
                    CREATE TABLE signatures(from_node INTEGER, packet INTEGER, public_key BLOB, report_id TEXT, observed_at REAL, \
                    PRIMARY KEY(from_node, packet))
                    """)
                // Every key this phone has signed with, so replacing one doesn't disown older reports.
                try run("CREATE TABLE my_keys(public_key BLOB PRIMARY KEY)")
                try run("ALTER TABLE outgoing ADD COLUMN parent INTEGER")
                try run("ALTER TABLE outgoing ADD COLUMN data BLOB")
                try run("PRAGMA user_version = 3")
            }
        }
        if version < 4 {
            try transaction {
                try run("CREATE TABLE notes(id INTEGER PRIMARY KEY, latitude REAL, longitude REAL, text TEXT)")
                try run("PRAGMA user_version = 4")
            }
        }
        if version < 5 {
            try transaction {
                try run("CREATE TABLE lines(id INTEGER PRIMARY KEY, name TEXT, points TEXT)")
                try run("PRAGMA user_version = 5")
            }
        }
        if version < 6 {
            try transaction {
                try run("ALTER TABLE decisions ADD COLUMN keep_until REAL")
                try run("PRAGMA user_version = 6")
            }
        }
        if version < 7 {
            try transaction {
                try run("CREATE TABLE incidents(from_node INTEGER, packet INTEGER, incident INTEGER, PRIMARY KEY(from_node, packet))")
                // Pairs the owner said are different, so they aren't suggested again.
                try run("""
                    CREATE TABLE apart(from_node INTEGER, packet INTEGER, other_from INTEGER, other_packet INTEGER, \
                    PRIMARY KEY(from_node, packet, other_from, other_packet))
                    """)
                try run("PRAGMA user_version = 7")
            }
        }
        if version < 8 {
            try transaction {
                try run("""
                    CREATE TABLE followups(from_node INTEGER, packet INTEGER, body TEXT, PRIMARY KEY(from_node, packet), \
                    FOREIGN KEY(from_node, packet) REFERENCES messages(from_node, packet))
                    """)
                // Earlier builds kept any they heard as chat.
                let heard = try rows("SELECT from_node, packet, text FROM messages WHERE text LIKE 'Update %' OR text LIKE 'Ended %'") {
                    (ReportKey(from: UInt32(truncatingIfNeeded: $0.int(0)), packet: UInt32(truncatingIfNeeded: $0.int(1))), $0.string(2) ?? "")
                }
                for (key, text) in heard { try addFollowUp(key, text) }
                try run("PRAGMA user_version = 8")
            }
        }
        if version < 9 {
            try transaction {
                try run("ALTER TABLE messages ADD COLUMN from_file INTEGER NOT NULL DEFAULT 0")
                // Kept for good, so a report can be handed on with its proof. The proofs table only holds the newest.
                try run("ALTER TABLE signatures ADD COLUMN frame BLOB")
                let frames = try rows("SELECT from_node, frame FROM proofs") { ($0.int(0), $0.data(1) ?? Data()) }
                for (from, frame) in frames {
                    guard let proof = DIA1.check(frame) else { continue }
                    try run("UPDATE signatures SET frame = ? WHERE from_node = ? AND report_id = ? AND public_key = ?",
                            [frame, from, proof.reportID, proof.publicKey])
                }
                try run("PRAGMA user_version = 9")
            }
        }
        if version < 10 {
            try transaction {
                try run("""
                    CREATE TABLE relay_parts(from_node INTEGER, channel TEXT, network INTEGER, transfer BLOB, count INTEGER, part INTEGER, \
                    data BLOB, heard_at REAL, PRIMARY KEY(from_node, channel, network, transfer, count, part))
                    """)
                // Whole transactions. Ones this phone sent have no from_node.
                try run("""
                    CREATE TABLE relays(id INTEGER PRIMARY KEY AUTOINCREMENT, from_node INTEGER, channel TEXT, network INTEGER, \
                    transfer BLOB, raw BLOB, at REAL)
                    """)
                try run("PRAGMA user_version = 10")
            }
        }
        if version < 11 {
            try transaction {
                try run("""
                    CREATE TABLE coverage(cell_row INTEGER, cell_column INTEGER, direct INTEGER, relayed INTEGER, signal REAL, day TEXT, \
                    PRIMARY KEY(cell_row, cell_column))
                    """)
                try run("PRAGMA user_version = 11")
            }
        }
        if version < 12 {
            try transaction {
                // The same note or line on the owner's other device has the same uid.
                for table in ["notes", "lines"] {
                    try run("ALTER TABLE \(table) ADD COLUMN uid TEXT")
                    for id in try rows("SELECT id FROM \(table)", read: { $0.int(0) }) {
                        try run("UPDATE \(table) SET uid = ? WHERE id = ?", [Sync.newUID(), id])
                    }
                }
                try run("CREATE TABLE sync(id INTEGER PRIMARY KEY CHECK(id = 1), base BLOB, synced_at REAL)")
                try run("PRAGMA user_version = 12")
            }
        }
        if version < 13 {
            try transaction {
                // The latest word from each key about each report, kept because one can arrive before its report.
                try run("""
                    CREATE TABLE checks(channel TEXT, public_key BLOB, from_node INTEGER, packet INTEGER, digest BLOB, checked INTEGER, \
                    time INTEGER, heard_at REAL, frame BLOB, PRIMARY KEY(channel, public_key, from_node, packet, digest))
                    """)
                try run("PRAGMA user_version = 13")
            }
        }
        if version < 14 {
            try transaction {
                // Other people's, kept apart from the owner's own notes and lines so sync never copies them.
                try run("""
                    CREATE TABLE layers(public_key BLOB, layer TEXT, revision INTEGER, content BLOB, added_at REAL, \
                    hidden INTEGER DEFAULT 0, PRIMARY KEY(public_key, layer))
                    """)
                // Ones the owner shares. The picks are sync IDs.
                try run("CREATE TABLE my_layers(layer TEXT PRIMARY KEY, name TEXT, picks TEXT, public_key BLOB, revision INTEGER, content BLOB)")
                try run("PRAGMA user_version = 14")
            }
        }
        if version < 15 {
            try transaction {
                // Channels are named by their key here, so a new key starts again with no roles.
                try run("""
                    CREATE TABLE roles(channel BLOB, organizer BLOB, member BLOB, rights INTEGER, time INTEGER, heard_at REAL, frame BLOB, \
                    PRIMARY KEY(channel, organizer, member))
                    """)
                try run("CREATE TABLE organizers(channel BLOB PRIMARY KEY, organizer BLOB)")
                try run("PRAGMA user_version = 15")
            }
        }
    }

    deinit { sqlite3_close(db) }

    /// Saves a message. False if this exact transmission was already saved.
    /// What the radio hears replaces the same transmission from a file. Call it inside a transaction.
    func save(from: UInt32, packet: UInt32, channel: String, text: String, at date: Date, radioSigned: Bool,
              fromFile: Bool = false) throws -> Bool {
        let key = [Int64(from), Int64(packet)]
        if !fromFile, let old = try rows("SELECT text FROM messages WHERE from_node = ? AND packet = ? AND from_file = 1", key,
                                         read: { $0.string(0) }).first {
            // Decisions about other words, or a signature for them, don't carry over.
            let same = old == text
            for table in ["reports", "followups"] + (same ? [] : ["signatures", "decisions", "incidents", "apart"]) + ["messages"] {
                try run("DELETE FROM \(table) WHERE from_node = ? AND packet = ?", key)
            }
            if !same { try run("DELETE FROM apart WHERE other_from = ? AND other_packet = ?", key) }
        }
        try run("INSERT OR IGNORE INTO messages VALUES(?,?,?,?,?,?,?)",
                key + [channel, text, date.timeIntervalSince1970, Int64(radioSigned ? 1 : 0), Int64(fromFile ? 1 : 0)])
        return sqlite3_changes(db) > 0
    }

    /// The text saved for a transmission, or nil.
    func savedText(_ key: ReportKey) throws -> String? {
        try rows("SELECT text FROM messages WHERE from_node = ? AND packet = ?", [Int64(key.from), Int64(key.packet)]) { $0.string(0) }
            .first ?? nil
    }

    /// Notes a signature that has been checked against the saved text.
    func sign(_ key: ReportKey, _ proof: DIA1.Proof, frame: Data) throws {
        try run("INSERT OR IGNORE INTO signatures VALUES(?,?,?,?,?,?)",
                [Int64(key.from), Int64(key.packet), proof.publicKey, proof.reportID, proof.observedAt.timeIntervalSince1970, frame])
    }

    /// What can be handed on from one channel, newest first: reports and follow-ups this phone heard, sent, or can prove.
    func shareable(channel: String, since: Date) throws -> [ReportsFile.Message] {
        try rows("""
            SELECT m.from_node, m.packet, m.received_at, m.text, s.frame FROM messages m \
            LEFT JOIN signatures s ON s.from_node = m.from_node AND s.packet = m.packet \
            LEFT JOIN decisions d ON d.from_node = m.from_node AND d.packet = m.packet \
            LEFT JOIN outgoing o ON o.from_node = m.from_node AND o.packet = m.packet \
            WHERE m.channel = ? AND m.received_at >= ? AND (m.from_file = 0 OR s.frame IS NOT NULL) \
            AND d.verdict IS NOT 'declined' AND (o.state IS NULL OR o.state IN ('sent', 'uncertain', 'dismissed')) \
            AND (EXISTS(SELECT 1 FROM reports r WHERE r.from_node = m.from_node AND r.packet = m.packet) \
            OR EXISTS(SELECT 1 FROM followups f WHERE f.from_node = m.from_node AND f.packet = m.packet)) \
            ORDER BY m.received_at DESC LIMIT ?
            """, [channel, since.timeIntervalSince1970, Int64(ReportsFile.maxMessages)]) {
            ReportsFile.Message(from: UInt32(truncatingIfNeeded: $0.int(0)), packet: UInt32(truncatingIfNeeded: $0.int(1)),
                                heard: Date(timeIntervalSince1970: $0.double(2) ?? 0), text: $0.string(3) ?? "", companion: $0.data(4))
        }
    }

    /// Channels that have anything to hand on.
    func channelsWithReports() throws -> [String] {
        try rows("""
            SELECT DISTINCT m.channel FROM messages m JOIN reports r ON r.from_node = m.from_node AND r.packet = m.packet \
            ORDER BY m.channel
            """) { $0.string(0) ?? "" }
    }

    func isOutgoing(_ key: ReportKey) throws -> Bool {
        try !rows("SELECT 1 FROM outgoing WHERE from_node = ? AND packet = ?", [Int64(key.from), Int64(key.packet)]) { $0.int(0) }.isEmpty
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

    /// Notes that a saved message is a follow-up. False if it isn't one.
    @discardableResult
    func addFollowUp(_ key: ReportKey, _ text: String) throws -> Bool {
        let body = DIA1.split(text).body
        guard FollowUp(body) != nil else { return false }
        try run("INSERT OR IGNORE INTO followups VALUES(?,?,?)", [Int64(key.from), Int64(key.packet), body])
        return true
    }

    private func followUps(mine: Set<Data>) throws -> [FollowUp.Entry] {
        try rows("""
            SELECT f.from_node, f.packet, f.body, m.channel, m.received_at, n.long_name, s.public_key, c.callsign, c.revoked, \
            s.report_id, o.state, m.from_file FROM followups f \
            JOIN messages m ON m.from_node = f.from_node AND m.packet = f.packet \
            LEFT JOIN nodes n ON n.number = f.from_node \
            LEFT JOIN signatures s ON s.from_node = f.from_node AND s.packet = f.packet \
            LEFT JOIN contacts c ON c.public_key = s.public_key \
            LEFT JOIN outgoing o ON o.from_node = f.from_node AND o.packet = f.packet
            """) { row -> FollowUp.Entry? in
            guard let followUp = FollowUp(row.string(2) ?? "") else { return nil }
            let from = UInt32(truncatingIfNeeded: row.int(0)), key = row.data(6)
            return FollowUp.Entry(followUp: followUp, key: ReportKey(from: from, packet: UInt32(truncatingIfNeeded: row.int(1))),
                                  channel: row.string(3) ?? "", at: Date(timeIntervalSince1970: row.double(4) ?? 0),
                                  senderName: Self.name(row.string(5), from), signerKey: key,
                                  signer: Self.signer(key, callsign: row.string(7), revoked: row.int(8) == 1, mine: mine),
                                  signedID: row.string(9), delivery: row.string(10).flatMap(OutgoingState.init),
                                  fromFile: row.int(11) == 1)
        }.compactMap { $0 }
    }

    private static func name(_ long: String?, _ node: UInt32) -> String {
        long.flatMap { $0.isEmpty ? nil : $0 } ?? String(format: "!%08x", node)
    }

    private static func signer(_ key: Data?, callsign: String?, revoked: Bool, mine: Set<Data>) -> Signer? {
        guard let key else { return nil }
        // Revoked comes first: a key you replaced may be in someone else's hands.
        if let callsign, revoked { return .revoked(callsign) }
        if mine.contains(key) { return .me }
        return callsign.map(Signer.contact) ?? .unknown
    }

    func place(_ id: Int64, at place: Coordinate) throws {
        try run("UPDATE reports SET latitude = ?, longitude = ?, review_reason = NULL WHERE id = ?",
                [place.latitude, place.longitude, id])
    }

    /// One report per signed report ID: a signed report sent again is the same report, so it can't undo a decline.
    func reports() throws -> [Report] {
        let mine = Set(try myKeys())
        let all = try rows("""
            SELECT r.id, r.from_node, r.packet, r.tag, r.details, m.text, m.received_at, m.radio_signed, r.said_here, \
            r.latitude, r.longitude, r.review_reason, n.long_name, r.place_note, d.verdict, d.note, d.latitude, d.longitude, o.state, \
            s.public_key, s.observed_at, c.callsign, c.revoked, s.report_id, d.keep_until, i.incident, m.channel, m.from_file \
            FROM reports r JOIN messages m ON m.from_node = r.from_node AND m.packet = r.packet \
            LEFT JOIN nodes n ON n.number = r.from_node \
            LEFT JOIN decisions d ON d.from_node = r.from_node AND d.packet = r.packet \
            LEFT JOIN outgoing o ON o.from_node = r.from_node AND o.packet = r.packet \
            LEFT JOIN signatures s ON s.from_node = r.from_node AND s.packet = r.packet \
            LEFT JOIN contacts c ON c.public_key = s.public_key \
            LEFT JOIN incidents i ON i.from_node = r.from_node AND i.packet = r.packet \
            ORDER BY m.received_at DESC, r.id DESC
            """) { row in
            let place: Report.Placement = if let lat = row.double(9), let lon = row.double(10) {
                .placed(Coordinate(latitude: lat, longitude: lon))
            } else {
                .needsReview(row.string(11) ?? "The location isn't clear")
            }
            let from = UInt32(truncatingIfNeeded: row.int(1))
            var moved: Coordinate?
            if let lat = row.double(16), let lon = row.double(17) { moved = Coordinate(latitude: lat, longitude: lon) }
            let key = row.data(19)
            return Report(id: row.int(0), from: from, packet: UInt32(truncatingIfNeeded: row.int(2)),
                          tag: row.string(3) ?? "", details: row.string(4) ?? "", text: row.string(5) ?? "",
                          observedAt: Date(timeIntervalSince1970: row.double(6) ?? 0),
                          source: row.int(7) == 1 ? .radioSigned : .unsigned, placement: place,
                          saidHere: row.int(8) == 1, placeNote: row.string(13),
                          senderName: Self.name(row.string(12), from),
                          verdict: row.string(14).flatMap(Verdict.init), note: row.string(15) ?? "", movedTo: moved,
                          keepUntil: row.double(24).map { Date(timeIntervalSince1970: $0) }, incident: row.isNull(25) ? nil : row.int(25),
                          delivery: row.string(18).flatMap(OutgoingState.init),
                          signerKey: key, signedAt: row.double(20).map { Date(timeIntervalSince1970: $0) },
                          signer: Self.signer(key, callsign: row.string(21), revoked: row.int(22) == 1, mine: mine),
                          reportID: row.string(23), channel: row.string(26) ?? "", fromFile: row.int(27) == 1)
        }
        // Newest first, so walk from the oldest: the first copy heard stands for the rest.
        var seen: [String: Int64] = [:]
        var repeats: Set<Int64> = []
        var copies: [String: [ReportKey]] = [:]
        for report in all.reversed() {
            guard let id = report.reportID else { continue }
            copies[id, default: []].append(report.key)
            if let first = seen[id] {
                // Prefer a copy the owner has already decided on, then one this phone's radio heard.
                let stands = all.first { $0.id == first }
                if stands?.verdict == nil, report.verdict != nil || (stands?.fromFile == true && !report.fromFile) {
                    repeats.insert(first)
                    seen[id] = report.id
                } else {
                    repeats.insert(report.id)
                }
            } else {
                seen[id] = report.id
            }
        }
        let kept = all.filter { !repeats.contains($0.id) }.map { report in
            guard let id = report.reportID, let others = copies[id], others.count > 1 else { return report }
            var report = report
            report.repeats = others.filter { $0 != report.key }
            return report
        }
        return FollowUp.attach(try followUps(mine: mine), to: try withChecks(kept, mine: mine))
    }


    // MARK: Decisions

    /// Accepts, verifies or declines a report, or with nil takes that back. A moved pin stays.
    func decide(_ report: Report, _ verdict: Verdict?, note: String = "", at date: Date = Date()) throws {
        try decisionRow(for: report)
        try run("UPDATE decisions SET verdict = ?, note = ?, decided_at = ? WHERE from_node = ? AND packet = ?",
                [verdict?.rawValue, note, date.timeIntervalSince1970, Int64(report.from), Int64(report.packet)])
    }

    /// Places or moves the owner's pin. Nil goes back to the received location.
    func pin(_ report: Report, at place: Coordinate?, date: Date = Date()) throws {
        try decisionRow(for: report)
        try run("UPDATE decisions SET latitude = ?, longitude = ?, decided_at = ? WHERE from_node = ? AND packet = ?",
                [place?.latitude, place?.longitude, date.timeIntervalSince1970, Int64(report.from), Int64(report.packet)])
    }

    /// Sets when this report leaves the map. Nil goes back to its category's time.
    func keep(_ report: Report, until date: Date?) throws {
        try decisionRow(for: report)
        try run("UPDATE decisions SET keep_until = ? WHERE from_node = ? AND packet = ?",
                [date?.timeIntervalSince1970, Int64(report.from), Int64(report.packet)])
    }

    private func decisionRow(for report: Report) throws {
        try run("INSERT OR IGNORE INTO decisions(from_node, packet) VALUES(?,?)", [Int64(report.from), Int64(report.packet)])
    }

    // MARK: Groups

    private func members(with report: Report) throws -> [ReportKey] {
        let found = try rows("""
            SELECT from_node, packet FROM incidents WHERE incident = \
            (SELECT incident FROM incidents WHERE from_node = ? AND packet = ?)
            """, [Int64(report.from), Int64(report.packet)]) {
            ReportKey(from: UInt32(truncatingIfNeeded: $0.int(0)), packet: UInt32(truncatingIfNeeded: $0.int(1)))
        }
        return found.isEmpty ? [report.key] : found
    }

    /// Puts two reports, and any already grouped with them, in one group.
    func group(_ a: Report, _ b: Report) throws {
        try transaction {
            let keys = try Set(members(with: a) + members(with: b))
            let next = (try rows("SELECT MAX(incident) FROM incidents") { $0.int(0) }.first ?? 0) + 1
            for key in keys { try run("INSERT OR REPLACE INTO incidents VALUES(?,?,?)", [Int64(key.from), Int64(key.packet), next]) }
        }
    }

    /// Takes one report out of its group, and doesn't suggest putting it back.
    func ungroup(_ report: Report) throws {
        try transaction {
            let rest = try members(with: report).filter { $0 != report.key }
            try run("DELETE FROM incidents WHERE from_node = ? AND packet = ?", [Int64(report.from), Int64(report.packet)])
            if rest.count == 1 { // one report isn't a group
                try run("DELETE FROM incidents WHERE from_node = ? AND packet = ?", [Int64(rest[0].from), Int64(rest[0].packet)])
            }
            for key in rest { try keepApart(report.key, key) }
        }
    }

    /// Remembers that two reports, and any grouped with them, are different incidents.
    func notSame(_ a: Report, _ b: Report) throws {
        try transaction {
            let others = try members(with: b)
            guard !others.contains(a.key) else { return } // they're grouped: take one out instead
            for key in try members(with: a) { for other in others { try keepApart(key, other) } }
        }
    }

    private func keepApart(_ a: ReportKey, _ b: ReportKey) throws {
        try run("INSERT OR IGNORE INTO apart VALUES(?,?,?,?)", [Int64(a.from), Int64(a.packet), Int64(b.from), Int64(b.packet)])
    }

    func apart() throws -> Set<Grouping.Apart> {
        Set(try rows("SELECT from_node, packet, other_from, other_packet FROM apart") { row in
            func key(_ i: Int32) -> ReportKey {
                ReportKey(from: UInt32(truncatingIfNeeded: row.int(i)), packet: UInt32(truncatingIfNeeded: row.int(i + 1)))
            }
            return Grouping.Apart(key(0), key(2))
        })
    }

    // MARK: Chat

    /// Messages on a channel that aren't reports, oldest first. Ones this phone sent are in the outgoing queue instead.
    func chat(channel: String) throws -> [HeardMessage] {
        try rows("""
            SELECT m.from_node, m.packet, m.text, m.received_at, n.long_name FROM messages m \
            LEFT JOIN nodes n ON n.number = m.from_node WHERE m.channel = ? AND m.from_file = 0 \
            AND NOT EXISTS(SELECT 1 FROM reports r WHERE r.from_node = m.from_node AND r.packet = m.packet) \
            AND NOT EXISTS(SELECT 1 FROM outgoing o WHERE o.from_node = m.from_node AND o.packet = m.packet) \
            ORDER BY m.received_at, m.rowid
            """, [channel]) { row in
            let from = UInt32(truncatingIfNeeded: row.int(0))
            let name = row.string(4) ?? ""
            return HeardMessage(from: from, packet: UInt32(truncatingIfNeeded: row.int(1)), text: row.string(2) ?? "",
                                at: Date(timeIntervalSince1970: row.double(3) ?? 0),
                                senderName: name.isEmpty ? String(format: "!%08x", from) : name)
        }
    }

    // MARK: Outgoing queue

    @discardableResult
    func addOutgoing(kind: OutgoingKind, channel: String, publicOK: Bool, packet: UInt32, text: String, at date: Date,
                     parent: Int64? = nil, data: Data? = nil) throws -> Int64 {
        try run("""
            INSERT INTO outgoing(kind, channel, public_ok, packet, text, state, created_at, approved_at, parent, data) \
            VALUES(?,?,?,?,?,?,?,?,?,?)
            """, [kind.rawValue, channel, Int64(publicOK ? 1 : 0), Int64(packet), text, OutgoingState.waiting.rawValue,
                  date.timeIntervalSince1970, date.timeIntervalSince1970, parent, data])
        return sqlite3_last_insert_rowid(db)
    }

    /// Oldest first.
    func outgoing() throws -> [Outgoing] {
        try rows("""
            SELECT id, kind, channel, public_ok, packet, text, state, created_at, approved_at, from_node, parent, data FROM outgoing \
            ORDER BY id
            """) { row in
            Outgoing(id: row.int(0), kind: row.string(1).flatMap(OutgoingKind.init) ?? .chat, channel: row.string(2) ?? "",
                     publicOK: row.int(3) == 1, packet: UInt32(truncatingIfNeeded: row.int(4)), text: row.string(5) ?? "",
                     state: row.string(6).flatMap(OutgoingState.init) ?? .uncertain,
                     createdAt: Date(timeIntervalSince1970: row.double(7) ?? 0),
                     approvedAt: Date(timeIntervalSince1970: row.double(8) ?? 0),
                     from: row.isNull(9) ? nil : UInt32(truncatingIfNeeded: row.int(9)),
                     parent: row.isNull(10) ? nil : row.int(10), data: row.data(11))
        }
    }

    func update(_ item: Outgoing) throws {
        try run("UPDATE outgoing SET public_ok = ?, state = ?, approved_at = ?, from_node = ? WHERE id = ?",
                [Int64(item.publicOK ? 1 : 0), item.state.rawValue, item.approvedAt.timeIntervalSince1970,
                 item.from.map { Int64($0) }, item.id])
    }

    /// Removes a queued item, and the local copy of its report if one was saved.
    func remove(_ item: Outgoing) throws {
        try transaction {
            // The row on screen may be out of date: once it may have left the phone, removing it takes nothing back.
            guard let saved = try outgoing().first(where: { $0.id == item.id }),
                  saved.state == .waiting || saved.state == .failed else { return }
            try erase(saved)
        }
    }

    /// Call it inside a transaction.
    private func erase(_ item: Outgoing) throws {
        if let from = item.from {
            for table in ["reports", "followups", "decisions", "signatures", "incidents", "apart", "messages"] {
                try run("DELETE FROM \(table) WHERE from_node = ? AND packet = ?", [Int64(from), Int64(item.packet)])
            }
            try run("DELETE FROM apart WHERE other_from = ? AND other_packet = ?", [Int64(from), Int64(item.packet)])
        }
        try run("DELETE FROM outgoing WHERE id = ? OR parent = ?", [item.id, item.id])
    }

    func removeCompanions(of parent: Int64) throws {
        try run("DELETE FROM outgoing WHERE parent = ? AND state != ?", [parent, OutgoingState.sending.rawValue])
    }

    func noteAttempt(at date: Date) throws {
        try run("DELETE FROM sends WHERE at < ?", [date.timeIntervalSince1970 - 60])
        try run("INSERT INTO sends VALUES(?)", [date.timeIntervalSince1970])
    }

    func clampAttempts(to now: Date) throws {
        try run("UPDATE sends SET at = ? WHERE at > ?", [now.timeIntervalSince1970, now.timeIntervalSince1970])
    }

    func attempts() throws -> [Date] {
        try rows("SELECT at FROM sends ORDER BY at") { Date(timeIntervalSince1970: $0.double(0) ?? 0) }
    }

    /// Takes one row out of the queue. Call it inside a transaction.
    func drop(_ item: Outgoing) throws { try run("DELETE FROM outgoing WHERE id = ?", [item.id]) }

    // MARK: Radio coverage

    func save(_ cell: CoverageCell) throws {
        try run("INSERT OR REPLACE INTO coverage VALUES(?,?,?,?,?,?)",
                [Int64(cell.row), Int64(cell.column), Int64(cell.direct), Int64(cell.relayed), cell.signal, cell.day])
    }

    func coverage() throws -> [CoverageCell] {
        try rows("SELECT cell_row, cell_column, direct, relayed, signal, day FROM coverage ORDER BY 1, 2") { row in
            var cell = CoverageCell(row: Int(row.int(0)), column: Int(row.int(1)))
            (cell.direct, cell.relayed, cell.signal, cell.day) = (Int(row.int(2)), Int(row.int(3)), row.double(4), row.string(5) ?? "")
            return cell
        }
    }

    func deleteCoverage() throws { try run("DELETE FROM coverage") }

    // MARK: Bitcoin transactions passing through

    static let unfinishedRelays = 20
    static let unfinishedRelayAge: TimeInterval = 24 * 3600
    private static let keptRelays = 50

    /// Saves one part, and the whole transaction once the last one is in. True if there's something new to show.
    func save(_ frame: RelayFrame, from: UInt32, channel: String, at date: Date) throws -> Bool {
        let network = Int64(frame.network.rawValue), key: [Any?] = [Int64(from), channel, network, frame.transfer]
        let same = "from_node = ? AND channel = ? AND network = ? AND transfer = ?"
        var changed = false
        try transaction {
            try run("DELETE FROM relay_parts WHERE heard_at < ?", [date.timeIntervalSince1970 - Self.unfinishedRelayAge])
            // A part sent again after it all arrived isn't a new transaction.
            guard try rows("SELECT 1 FROM relays WHERE \(same)", key, read: { $0.int(0) }).isEmpty else { return }
            let group = key + [Int64(frame.count)]
            let saved = try rows("SELECT data FROM relay_parts WHERE \(same) AND count = ? AND part = ?", group + [Int64(frame.part)]) { $0.data(0) }
            if let saved = saved.first {
                guard saved != frame.data else { return }
                // Two versions of one part: there's no telling which is right.
                try run("DELETE FROM relay_parts WHERE \(same) AND count = ?", group)
                changed = true
                return
            }
            try run("INSERT INTO relay_parts VALUES(?,?,?,?,?,?,?,?)", group + [Int64(frame.part), frame.data, date.timeIntervalSince1970])
            changed = true
            let parts = try rows("SELECT data FROM relay_parts WHERE \(same) AND count = ? ORDER BY part", group) { $0.data(0) ?? Data() }
            guard parts.count == frame.count else { return try dropOldestParts() }
            try run("DELETE FROM relay_parts WHERE \(same) AND count = ?", group)
            guard let whole = RelayFrame.join(parts, transfer: frame.transfer) else { return }
            try run("INSERT INTO relays(from_node, channel, network, transfer, raw, at) VALUES(?,?,?,?,?,?)", key + [whole.raw, date.timeIntervalSince1970])
            try run("DELETE FROM relays WHERE from_node IS NOT NULL AND id NOT IN (SELECT id FROM relays WHERE from_node IS NOT NULL ORDER BY id DESC LIMIT ?)", [Int64(Self.keptRelays)])
        }
        return changed
    }

    private func dropOldestParts() throws {
        let groups = try rows("""
            SELECT from_node, channel, network, transfer, count FROM relay_parts GROUP BY 1, 2, 3, 4, 5 ORDER BY MAX(heard_at) DESC, MAX(rowid) DESC
            """) { [$0.int(0), $0.string(1), $0.int(2), $0.data(3), $0.int(4)] as [Any?] }
        for group in groups.dropFirst(Self.unfinishedRelays) {
            try run("DELETE FROM relay_parts WHERE from_node = ? AND channel = ? AND network = ? AND transfer = ? AND count = ?", group)
        }
    }

    /// Remembers one this phone sends. Call it inside a transaction.
    func addSentRelay(_ relay: BitcoinTransaction, network: BitcoinNetwork, channel: String, at date: Date) throws {
        let key: [Any?] = [channel, Int64(network.rawValue), RelayFrame.transfer(of: relay.raw)]
        guard try rows("SELECT 1 FROM relays WHERE from_node IS NULL AND channel = ? AND network = ? AND transfer = ?", key, read: { $0.int(0) }).isEmpty else { return }
        try run("INSERT INTO relays(channel, network, transfer, raw, at) VALUES(?,?,?,?,?)", key + [relay.raw, date.timeIntervalSince1970])
    }

    /// Newest first.
    func relays() throws -> [Relay] {
        try rows("""
            SELECT r.id, r.from_node, r.channel, r.network, r.raw, r.at, n.long_name FROM relays r \
            LEFT JOIN nodes n ON n.number = r.from_node ORDER BY r.id DESC
            """) { row -> Relay? in
            guard let network = BitcoinNetwork(rawValue: UInt8(truncatingIfNeeded: row.int(3))),
                  let transaction = try? BitcoinTransaction(row.data(4) ?? Data()) else { return nil }
            let from = row.isNull(1) ? nil : UInt32(truncatingIfNeeded: row.int(1))
            return Relay(id: row.int(0), network: network, channel: row.string(2) ?? "", transaction: transaction,
                         at: Date(timeIntervalSince1970: row.double(5) ?? 0), from: from,
                         senderName: from.map { Self.name(row.string(6), $0) } ?? "")
        }.compactMap { $0 }
    }

    func partialRelays(now: Date = Date()) throws -> [PartialRelay] {
        try rows("""
            SELECT p.from_node, p.channel, p.network, hex(p.transfer), p.count, group_concat(p.part), MAX(p.heard_at), n.long_name \
            FROM relay_parts p LEFT JOIN nodes n ON n.number = p.from_node WHERE p.heard_at >= ? \
            GROUP BY p.from_node, p.channel, p.network, p.transfer, p.count ORDER BY MAX(p.heard_at) DESC
            """, [now.timeIntervalSince1970 - Self.unfinishedRelayAge]) { row in
            PartialRelay(id: [row.string(0), row.string(1), row.string(2), row.string(3), row.string(4)].map { $0 ?? "" }.joined(separator: "/"),
                         senderName: Self.name(row.string(7), UInt32(truncatingIfNeeded: row.int(0))), count: Int(row.int(4)),
                         have: Set((row.string(5) ?? "").split(separator: ",").compactMap { Int($0) }),
                         lastHeard: Date(timeIntervalSince1970: row.double(6) ?? 0))
        }
    }

    /// Removes one from the list, and any of its parts still waiting to go.
    func delete(_ relay: Relay) throws {
        try transaction {
            if relay.from == nil {
                for item in try outgoing() where item.kind == .relay && item.channel == relay.channel && item.state != .sending {
                    if let frame = item.data.flatMap(RelayFrame.init), frame.transfer == relay.transfer, frame.network == relay.network { try drop(item) }
                }
            }
            try run("DELETE FROM relays WHERE id = ?", [relay.id])
        }
    }

    // MARK: Shared checks

    static let keptChecks = 500

    /// Keeps the latest from each key about each report. True if this one is news.
    @discardableResult
    func save(_ check: SharedCheck, frame: Data, channel: String, at date: Date, keep: Int = keptChecks) throws -> Bool {
        let (last, about) = (try self.check(check.subject, by: check.publicKey, channel: channel), check.subject)
        // At the same time, the one that takes it back wins.
        if let last, check.time < last.time || (check.time == last.time && (check.checked || !last.checked)) { return false }
        try run("INSERT OR REPLACE INTO checks VALUES(?,?,?,?,?,?,?,?,?)",
                [channel, check.publicKey, Int64(about.from), Int64(about.packet), about.digest, Int64(check.checked ? 1 : 0),
                 Int64(check.time), date.timeIntervalSince1970, frame])
        // The oldest from unknown keys go first, so strangers can't push out contacts. The owner's own always stay.
        try run("""
            DELETE FROM checks WHERE rowid IN (SELECT k.rowid FROM checks k LEFT JOIN contacts c ON c.public_key = k.public_key \
            WHERE k.public_key NOT IN (SELECT public_key FROM my_keys) \
            ORDER BY c.public_key IS NOT NULL AND c.revoked = 0 DESC, k.heard_at DESC, k.rowid DESC LIMIT -1 OFFSET ?)
            """, [Int64(keep)])
        return true
    }

    func check(_ about: SharedCheck.Subject, by key: Data, channel: String) throws -> SharedCheck? {
        try rows("SELECT frame FROM checks WHERE channel = ? AND public_key = ? AND from_node = ? AND packet = ? AND digest = ?",
                 [channel, key, Int64(about.from), Int64(about.packet), about.digest]) { $0.data(0) }.first?.flatMap(SharedCheck.init)
    }

    func forgetCheck(_ about: SharedCheck.Subject, by key: Data, channel: String) throws {
        try run("DELETE FROM checks WHERE channel = ? AND public_key = ? AND from_node = ? AND packet = ? AND digest = ?",
                [channel, key, Int64(about.from), Int64(about.packet), about.digest])
    }

    /// Adds who says they checked each report. Contacts can change, so this is worked out each time.
    private func withChecks(_ reports: [Report], mine: Set<Data>) throws -> [Report] {
        struct About: Hashable { var channel: String; var subject: SharedCheck.Subject }
        struct Said { var key: Data; var checked: Bool; var frame: Data; var callsign: String?; var revoked: Bool }
        let all = try rows("""
            SELECT k.channel, k.from_node, k.packet, k.digest, k.public_key, k.checked, k.frame, c.callsign, c.revoked \
            FROM checks k LEFT JOIN contacts c ON c.public_key = k.public_key ORDER BY c.callsign, k.heard_at
            """) { row in
            (About(channel: row.string(0) ?? "", subject: .init(from: UInt32(truncatingIfNeeded: row.int(1)), packet: UInt32(truncatingIfNeeded: row.int(2)),
                                                                digest: row.data(3) ?? Data())),
             Said(key: row.data(4) ?? Data(), checked: row.int(5) == 1, frame: row.data(6) ?? Data(), callsign: row.string(7), revoked: row.int(8) == 1))
        }
        guard !all.isEmpty else { return reports }
        let said = Dictionary(grouping: all, by: \.0), queue = try outgoing().filter { $0.kind == .check }
        return reports.map { report in
            guard let subject = report.checkSubject, let about = said[About(channel: report.channel, subject: subject)] else { return report }
            var report = report
            for (_, one) in about where !one.revoked {
                if mine.contains(one.key) {
                    if !report.isOwn { report.checks.mine = .init(checked: one.checked, item: queue.last { $0.data == one.frame }) }
                } else if one.checked, one.key != report.signerKey {
                    report.checks.others.append(.init(key: one.key, callsign: one.callsign))
                }
            }
            return report
        }
    }

    // MARK: Member roles

    static let keptRoles = 200

    /// Keeps the latest about each member, from contacts and the owner only. True if this one is news.
    /// The caller has checked that it was heard on the channel it names.
    @discardableResult
    func save(_ role: MemberRole, frame: Data, at date: Date, keep: Int = keptRoles) throws -> Bool {
        guard try myKeys().contains(role.organizer) || isContact(role.organizer), try !isRevoked(role.organizer) else { return false }
        var rights = role.rights
        if let last = try self.role(of: role.member, by: role.organizer, channel: role.channel) {
            guard role.time >= last.time else { return false }
            if role.time == last.time {
                rights.formIntersection(last.rights)
                guard rights != last.rights else { return false }
            }
        } else {
            let known = try rows("SELECT COUNT(*) FROM roles WHERE channel = ? AND organizer = ?", [role.channel, role.organizer]) { $0.int(0) }
            guard known.first ?? 0 < Int64(keep) else { return false }
        }
        try run("INSERT OR REPLACE INTO roles VALUES(?,?,?,?,?,?,?)",
                [role.channel, role.organizer, role.member, Int64(rights.rawValue), Int64(role.time), date.timeIntervalSince1970, frame])
        return true
    }

    func role(of member: Data, by organizer: Data, channel: Data) throws -> (rights: MemberRole.Rights, time: UInt32)? {
        try rows("SELECT rights, time FROM roles WHERE channel = ? AND organizer = ? AND member = ?", [channel, organizer, member]) {
            (MemberRole.Rights(rawValue: UInt8(truncatingIfNeeded: $0.int(0))), UInt32(truncatingIfNeeded: $0.int(1)))
        }.first
    }

    func forgetRole(of member: Data, by organizer: Data, channel: Data) throws {
        try run("DELETE FROM roles WHERE channel = ? AND organizer = ? AND member = ?", [channel, organizer, member])
    }

    /// Who the owner chose for a channel, even if that key has been revoked since.
    func organizer(of channel: Data) throws -> Data? {
        try rows("SELECT organizer FROM organizers WHERE channel = ?", [channel]) { $0.data(0) }.first ?? nil
    }

    func setOrganizer(_ key: Data?, of channel: Data) throws {
        guard let key else { return try run("DELETE FROM organizers WHERE channel = ?", [channel]) }
        try run("INSERT OR REPLACE INTO organizers VALUES(?,?)", [channel, key])
    }

    /// The roles that count on a channel now. Nil without an organizer, or once their key is revoked.
    func groupRoles(of channel: Data) throws -> GroupRoles? {
        guard let organizer = try organizer(of: channel), try !isRevoked(organizer) else { return nil }
        let name = try myKeys().contains(organizer) ? nil : contacts().first { $0.publicKey == organizer }?.callsign
        let members = try rows("""
            SELECT r.member, r.rights FROM roles r LEFT JOIN contacts c ON c.public_key = r.member \
            WHERE r.channel = ? AND r.organizer = ? AND r.rights != 0 AND COALESCE(c.revoked, 0) = 0
            """, [channel, organizer]) { ($0.data(0) ?? Data(), MemberRole.Rights(rawValue: UInt8(truncatingIfNeeded: $0.int(1)))) }
        return GroupRoles(organizer: organizer, organizerName: name, members: Dictionary(members) { $1 })
    }

    /// What the owner told a channel about each member, and how sending it went.
    func givenRoles(by organizer: Data, channel: Data) throws -> [Data: GivenRole] {
        let queue = try outgoing().filter { $0.kind == .role }
        let given = try rows("SELECT member, rights, frame FROM roles WHERE channel = ? AND organizer = ?", [channel, organizer]) { row in
            let frame = row.data(2)
            return (row.data(0) ?? Data(), GivenRole(rights: .init(rawValue: UInt8(truncatingIfNeeded: row.int(1))), item: queue.last { $0.data == frame }))
        }
        return Dictionary(given) { $1 }
    }

    func isContact(_ key: Data) throws -> Bool { try contacts().contains { $0.publicKey == key && !$0.revoked } }

    // MARK: Signatures and contacts

    /// Keeps a valid companion, the newest 256 of them.
    func save(proof frame: Data, from: UInt32, channel: String) throws {
        try run("INSERT OR IGNORE INTO proofs VALUES(?,?,?)", [Int64(from), channel, frame])
        try run("DELETE FROM proofs WHERE rowid <= (SELECT rowid FROM proofs ORDER BY rowid DESC LIMIT 1 OFFSET 256)")
    }

    /// Attaches any companion that matches a report from the same radio on the same channel.
    /// True if something changed. It never touches a decision or a pin.
    @discardableResult
    func matchProofs(from: UInt32, channel: String) throws -> Bool {
        let frames = try rows("SELECT frame FROM proofs WHERE from_node = ? AND channel = ?", [Int64(from), channel]) { $0.data(0) ?? Data() }
        let proofs = frames.compactMap { frame in DIA1.check(frame).map { (proof: $0, frame: frame) } }
        guard !proofs.isEmpty else { return false }
        let unsigned = try rows("""
            SELECT m.packet, m.text FROM messages m WHERE m.from_node = ? AND m.channel = ? \
            AND (EXISTS(SELECT 1 FROM reports r WHERE r.from_node = m.from_node AND r.packet = m.packet) \
            OR EXISTS(SELECT 1 FROM followups f WHERE f.from_node = m.from_node AND f.packet = m.packet)) \
            AND NOT EXISTS(SELECT 1 FROM signatures s WHERE s.from_node = m.from_node AND s.packet = m.packet)
            """, [Int64(from), channel]) { (packet: $0.int(0), text: $0.string(1) ?? "") }
        var changed = false
        // Damaged characters are saved as "�", so text holding one may not be what was signed.
        for message in unsigned where !message.text.unicodeScalars.contains("\u{FFFD}") {
            guard let proof = proofs.first(where: { DIA1.matches(message.text, $0.proof) }) else { continue }
            try sign(ReportKey(from: from, packet: UInt32(truncatingIfNeeded: message.packet)), proof.proof, frame: proof.frame)
            changed = true
        }
        return changed
    }

    func notes() throws -> [MapNote] {
        try rows("SELECT id, latitude, longitude, text FROM notes ORDER BY id DESC") {
            MapNote(id: $0.int(0), place: Coordinate(latitude: $0.double(1) ?? 0, longitude: $0.double(2) ?? 0), text: $0.string(3) ?? "")
        }
    }

    /// Adds a note, or with its ID changes one.
    func save(_ note: MapNote) throws {
        if note.id == 0 {
            try run("INSERT INTO notes(latitude, longitude, text, uid) VALUES(?,?,?,?)",
                    [note.place.latitude, note.place.longitude, note.text, Sync.newUID()])
        } else {
            try run("UPDATE notes SET text = ? WHERE id = ?", [note.text, note.id])
        }
    }

    func delete(_ note: MapNote) throws { try run("DELETE FROM notes WHERE id = ?", [note.id]) }

    /// Points are kept as "lat,lon;lat,lon".
    func lines() throws -> [MapLine] {
        try rows("SELECT id, name, points FROM lines ORDER BY id DESC") {
            let points = ($0.string(2) ?? "").split(separator: ";").compactMap { pair -> Coordinate? in
                let parts = pair.split(separator: ",").compactMap { Double($0) }
                return parts.count == 2 ? Coordinate(latitude: parts[0], longitude: parts[1]) : nil
            }
            return MapLine(id: $0.int(0), name: $0.string(1) ?? "", points: points)
        }
    }

    func save(_ line: MapLine) throws {
        let points = line.points.map { "\($0.latitude),\($0.longitude)" }.joined(separator: ";")
        try run("INSERT INTO lines(name, points, uid) VALUES(?,?,?)", [line.name, points, Sync.newUID()])
    }

    func delete(_ line: MapLine) throws { try run("DELETE FROM lines WHERE id = ?", [line.id]) }

    // MARK: Sync

    /// What sync compares: the owner's reviews and private map.
    func syncState() throws -> Sync.PhoneState {
        // Distress messages stay out of it, as on the desktop.
        let items = try reports().filter { $0.category != .sos }.map {
            Sync.PhoneState.Item(report: $0, text: Sync.hash($0.text), review: $0.syncReview)
        }
        return Sync.PhoneState(items: items, marks: try marks())
    }

    /// The owner's notes, lines and areas.
    func marks() throws -> [Sync.Mark] {
        let ids = try ["notes", "lines"].map { table in
            Dictionary(uniqueKeysWithValues: try rows("SELECT id, uid FROM \(table)") { ($0.int(0), $0.string(1) ?? "") })
        }
        return try notes().map { Sync.Mark(uid: ids[0][$0.id] ?? "", kind: "note", title: $0.text, points: [Sync.micro($0.place)]) }
            + lines().map { Sync.Mark(uid: ids[1][$0.id] ?? "", kind: "line", title: $0.name, points: $0.points.map(Sync.micro)) }
    }

    // MARK: Shared layers

    func layers() throws -> [HeldLayer] {
        try rows("SELECT public_key, content, hidden FROM layers ORDER BY added_at DESC, rowid DESC") { row -> HeldLayer? in
            guard let key = row.data(0), let layer = row.data(1).flatMap(SharedLayer.init(content:)) else { return nil }
            return HeldLayer(publicKey: key, layer: layer, isHidden: row.int(2) == 1)
        }.compactMap { $0 }
    }

    func news(_ signed: SharedLayer.Signed) throws -> LayerNews {
        if try myKeys().contains(signed.publicKey) { return .mine }
        let old = try rows("SELECT revision, content FROM layers WHERE public_key = ? AND layer = ?", [signed.publicKey, signed.layer.id]) {
            (revision: Int($0.int(0)), content: $0.data(1))
        }.first
        guard let old else { return .new }
        if old.content == signed.content { return .same }
        if old.revision == signed.layer.revision { return .differs }
        return old.revision < signed.layer.revision ? .update : .older
    }

    /// Adds a layer, or replaces the version that's here. An older one never replaces a newer one.
    func add(_ signed: SharedLayer.Signed, at date: Date = Date()) throws {
        try transaction {
            let news = try news(signed)
            guard news.canAdd else { return }
            if news == .new, try rows("SELECT COUNT(*) FROM layers", read: { $0.int(0) }).first ?? 0 >= 50 { throw LayerProblem.full }
            try run("""
                INSERT INTO layers(public_key, layer, revision, content, added_at) VALUES(?,?,?,?,?) ON CONFLICT(public_key, layer) \
                DO UPDATE SET revision = excluded.revision, content = excluded.content, added_at = excluded.added_at
                """, [signed.publicKey, signed.layer.id, Int64(signed.layer.revision), signed.content, date.timeIntervalSince1970])
        }
    }

    func hide(_ id: HeldLayer.ID, _ hidden: Bool) throws {
        try run("UPDATE layers SET hidden = ? WHERE public_key = ? AND layer = ?", [Int64(hidden ? 1 : 0), id.publicKey, id.layer])
    }

    func remove(_ id: HeldLayer.ID) throws { try run("DELETE FROM layers WHERE public_key = ? AND layer = ?", [id.publicKey, id.layer]) }

    func myLayers() throws -> [MyLayer] {
        let here = Set(try marks().map(\.uid))
        return try rows("SELECT layer, name, picks, revision FROM my_layers ORDER BY rowid DESC") {
            MyLayer(id: $0.string(0) ?? "", name: $0.string(1) ?? "", picks: ($0.string(2) ?? "").split(separator: " ").map(String.init).filter(here.contains),
                    made: Date(timeIntervalSince1970: Double($0.int(3))))
        }
    }

    /// Remembers what was picked and returns the file. If nothing changed, it holds the same content as last time.
    func makeLayer(_ id: String?, name: String, picks: [String], key: Curve25519.Signing.PrivateKey, at date: Date = Date()) throws -> (id: String, file: Data) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.unicodeScalars.count <= SharedLayer.maxName else { throw LayerProblem.name }
        var result: (id: String, file: Data)?
        try transaction {
            let marks = Dictionary(uniqueKeysWithValues: try marks().map { ($0.uid, $0) })
            guard !picks.isEmpty, picks.allSatisfy({ marks[$0] != nil }) else { throw LayerProblem.nothing }
            let items = picks.compactMap { marks[$0] }.map { SharedLayer.Item(kind: $0.kind, title: $0.title, points: $0.points) }
            let old = try rows("SELECT public_key, revision, content FROM my_layers WHERE layer = ?", [id ?? ""]) {
                (key: $0.data(0), revision: Int($0.int(1)), content: $0.data(2))
            }.first
            guard id == nil || old != nil else { throw LayerProblem.gone }
            let publicKey = key.publicKey.rawRepresentation
            var content = old?.content
            var layer = content.flatMap(SharedLayer.init(content:))
            if layer == nil || old?.key != publicKey || layer?.name != name || layer?.items != items {
                let next = SharedLayer(id: id ?? Sync.newUID(), revision: max(Int(date.timeIntervalSince1970), (old?.revision ?? 0) + 1), name: name, items: items)
                guard next.isUsable else { throw LayerProblem.tooMuch }
                (layer, content) = (next, try next.encoded())
            }
            guard let layer, let content else { return }
            result = (layer.id, try SharedLayer.seal(content, key: key))
            try run("""
                INSERT INTO my_layers VALUES(?,?,?,?,?,?) ON CONFLICT(layer) DO UPDATE SET name = excluded.name, picks = excluded.picks, \
                public_key = excluded.public_key, revision = excluded.revision, content = excluded.content
                """, [layer.id, name, picks.joined(separator: " "), publicKey, Int64(layer.revision), content])
        }
        guard let result else { throw LayerProblem.nothing }
        return result
    }

    func forgetMyLayer(_ id: String) throws { try run("DELETE FROM my_layers WHERE layer = ?", [id]) }

    func syncBase() throws -> Sync.Base? {
        try rows("SELECT base FROM sync") { $0.data(0) }.first?.flatMap { try? JSONDecoder().decode(Sync.Base.self, from: $0) }
    }

    func lastSynced() throws -> Date? {
        try rows("SELECT synced_at FROM sync") { $0.double(0) }.first?.map { Date(timeIntervalSince1970: $0) }
    }

    /// Saves this phone's side of a sync and the new base, both or neither.
    /// False, with nothing saved, if the owner changed something here since the plan was made.
    func finish(_ plan: Sync.Plan, base: Sync.Base, at date: Date = Date()) throws -> Bool {
        var saved = false
        try transaction {
            let now = try syncState()
            let reviews = Dictionary(uniqueKeysWithValues: now.items.map { ($0.report.id, $0.review) })
            guard Dictionary(uniqueKeysWithValues: now.marks.map { ($0.uid, $0) }) == plan.phoneBefore,
                  plan.pairs.allSatisfy({ reviews[$0.item.report.id] == $0.item.review }) else { return }
            for pair in plan.pairs {
                let (old, new, report) = (pair.item.review, pair.phoneAfter, pair.item.report)
                if new.only(.decision) != old.only(.decision) {
                    try decide(report, new.verdict.flatMap(Verdict.init), note: new.note, at: date)
                }
                if new.moved != old.moved { try pin(report, at: new.moved.map(Sync.place), date: date) }
                if new.keep != old.keep {
                    try keep(report, until: new.keep.map { $0 == 0 ? .distantFuture : Date(timeIntervalSince1970: Double($0)) })
                }
            }
            for (old, new) in plan.renamed {
                for table in ["notes", "lines"] { try run("UPDATE \(table) SET uid = ? WHERE uid = ?", [new, old]) }
                // What was picked for a shared layer stays picked.
                try run("UPDATE my_layers SET picks = REPLACE(picks, ?, ?)", [old, new])
            }
            let before = plan.renamedBefore
            for uid in Set(before.keys).union(plan.phoneAfter.keys).sorted() where before[uid] != plan.phoneAfter[uid] {
                try set(uid, from: before[uid], to: plan.phoneAfter[uid])
            }
            try run("INSERT OR REPLACE INTO sync VALUES(1,?,?)", [try JSONEncoder().encode(base), date.timeIntervalSince1970])
            saved = true
        }
        return saved
    }

    private func set(_ uid: String, from old: Sync.Mark?, to new: Sync.Mark?) throws {
        // Only the words changed, so the points keep all their digits.
        if let old, let new, old.kind == new.kind, old.points == new.points {
            let (table, column) = new.kind == "note" ? ("notes", "text") : ("lines", "name")
            return try run("UPDATE \(table) SET \(column) = ? WHERE uid = ?", [new.title, uid])
        }
        for table in ["notes", "lines"] { try run("DELETE FROM \(table) WHERE uid = ?", [uid]) }
        guard let new else { return }
        let places = new.points.map(Sync.place)
        if new.kind == "note" {
            try run("INSERT INTO notes(latitude, longitude, text, uid) VALUES(?,?,?,?)", [places[0].latitude, places[0].longitude, new.title, uid])
        } else {
            let points = places.map { "\($0.latitude),\($0.longitude)" }.joined(separator: ";")
            try run("INSERT INTO lines(name, points, uid) VALUES(?,?,?)", [new.title, points, uid])
        }
    }

    func rememberMyKey(_ publicKey: Data) throws { try run("INSERT OR IGNORE INTO my_keys VALUES(?)", [publicKey]) }

    func myKeys() throws -> [Data] { try rows("SELECT public_key FROM my_keys") { $0.data(0) ?? Data() } }

    func contacts() throws -> [ContactEntry] {
        try rows("SELECT public_key, callsign, revoked FROM contacts ORDER BY revoked, callsign") {
            ContactEntry(publicKey: $0.data(0) ?? Data(), callsign: $0.string(1) ?? "", revoked: $0.int(2) == 1)
        }
    }

    /// Adds a contact the person has checked. A key already known, or revoked, is left as it is.
    func add(_ contact: DIA1.Contact) throws {
        try run("INSERT OR IGNORE INTO contacts VALUES(?,?,0)", [contact.publicKey, contact.callsign])
    }

    func revoke(_ publicKey: Data) throws {
        try run("UPDATE contacts SET revoked = 1 WHERE public_key = ?", [publicKey])
    }

    /// Stops counting a key you replaced as yours. Like any revoked key, it can't come back.
    /// Nothing it signed goes out any more: unsent reports are removed, and sent ones lose a signature still waiting.
    func retireMyKey(_ publicKey: Data, callsign: String) throws {
        try transaction {
            try run("INSERT INTO contacts VALUES(?,?,1) ON CONFLICT(public_key) DO UPDATE SET revoked = 1", [publicKey, callsign])
            let queue = try outgoing()
            for var check in queue where (check.kind == .check || check.kind == .role) && check.signingKey == publicKey {
                switch check.state {
                case .waiting, .failed: try drop(check)
                case .uncertain:
                    check.state = .dismissed
                    try update(check)
                case .sending, .sent, .dismissed: break
                }
            }
            for companion in queue where companion.signingKey == publicKey && companion.state != .sent {
                guard var report = queue.first(where: { $0.id == companion.parent }) else { continue }
                switch report.state {
                case .waiting, .failed: try erase(report)
                case .uncertain:
                    // It may have gone, so its record stays, but it isn't offered again.
                    report.state = .dismissed
                    try update(report)
                    try removeCompanions(of: report.id)
                case .sending, .sent, .dismissed: try removeCompanions(of: report.id)
                }
            }
        }
    }

    func isRevoked(_ publicKey: Data) throws -> Bool {
        try !rows("SELECT 1 FROM contacts WHERE public_key = ? AND revoked = 1", [publicKey]) { $0.int(0) }.isEmpty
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
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
        func data(_ i: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, i) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
        /// By length, because a message can hold a zero byte and the rest of it mustn't be hidden.
        func string(_ i: Int32) -> String? {
            guard let text = sqlite3_column_text(statement, i) else { return nil }
            return String(decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
        }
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
            case let v as String: sqlite3_bind_text(statement, n, v, Int32(v.utf8.count), Self.transient)
            case let v as Data: _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, n, $0.baseAddress, Int32($0.count), Self.transient) }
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
