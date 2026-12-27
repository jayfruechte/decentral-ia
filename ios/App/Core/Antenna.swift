import Foundation

/// Where a radio on the mesh says it is. Kept in memory only: never saved, synced, put in a file or tied to a report.
struct Antenna: Identifiable, Equatable {
    var id: UInt32
    var name = ""
    var short = ""
    var position: NodePosition
    /// When it says it was there. Nil when it didn't say, or its clock was wrong.
    var placed: Date?
    var heard: Date?
    /// Set up to pass messages along.
    var isRelay = false
    var viaInternet = false

    var coordinate: Coordinate { position.coordinate }
    var title: String { name.isEmpty ? String(format: "Radio !%08x", id) : name }
    var isExact: Bool { position.uncertainty.map { $0 <= 25 } ?? false }

    /// Not saying isn't the same as exact.
    var accuracy: String {
        guard let meters = position.uncertainty else { return "It doesn't say how exact this is" }
        return isExact ? "Exact location" : "Approximate, within about \(MapLine.length(meters: meters))"
    }

    func age(at now: Date) -> String {
        if let placed { return "Location from \(Self.ago(placed, now))" }
        if let heard { return "Radio heard \(Self.ago(heard, now)), location age unknown" }
        return "Location age unknown"
    }

    /// Over a day old, or undated.
    func isOld(at now: Date) -> Bool { (placed ?? heard).map { now.timeIntervalSince($0) > 86400 } ?? true }

    static func ago(_ then: Date, _ now: Date) -> String {
        func say(_ n: Double, _ unit: String) -> String { "\(Int(n.rounded())) \(unit)\(Int(n.rounded()) == 1 ? "" : "s") ago" }
        let seconds = max(0, now.timeIntervalSince(then))
        if seconds < 90 { return "just now" }
        if seconds < 90 * 60 { return say(seconds / 60, "minute") }
        if seconds < 36 * 3600 { return say(seconds / 3600, "hour") }
        return say(seconds / 86400, "day")
    }

    /// How far to zoom so the whole area it could be in fits.
    var zoom: Double {
        guard !isExact, let meters = position.uncertainty else { return 15 }
        return min(14, max(9, 23 - log2(meters)))
    }
}

/// Every radio that has shared a location, from the attached radio's own list and from what it hears.
struct Antennas {
    /// The attached radio.
    private(set) var mine: UInt32?
    private var known: [UInt32: Antenna] = [:]
    /// Names can come before or after a location.
    private var names: [UInt32: NodeInfo] = [:]

    /// Yours first, then by name.
    var all: [Antenna] {
        known.values.map { antenna in
            var antenna = antenna
            if let node = names[antenna.id] {
                (antenna.name, antenna.short, antenna.isRelay) = (String(node.longName.prefix(40)), String(node.shortName.prefix(4)), node.isRelay)
            }
            return antenna
        }
        .sorted { a, b in
            if (a.id == mine) != (b.id == mine) { return a.id == mine }
            let order = a.title.localizedCaseInsensitiveCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    /// Another radio has its own list, so what the last one knew goes.
    mutating func attach(_ number: UInt32) {
        if mine != number { self = Antennas() }
        mine = number
    }

    mutating func hear(_ node: NodeInfo, now: Date = Date()) {
        if !node.longName.isEmpty || !node.shortName.isEmpty { names[node.number] = node }
        guard var position = node.position else { return }
        let old = known[node.number], placed = Inbox.date(position.time, now: now)
        if let before = old?.placed, let placed, placed < before { return }
        // The radio's list leaves out how exact a location is, so remember it from when we heard it.
        if position.precisionBits == 0, let old, old.coordinate == position.coordinate { position.precisionBits = old.position.precisionBits }
        known[node.number] = Antenna(id: node.number, position: position, placed: placed,
                                     heard: Inbox.date(node.lastHeard, now: now), viaInternet: node.viaInternet)
    }

    mutating func hear(_ packet: MeshPacket, now: Date = Date()) {
        let heard = Inbox.date(packet.receivedAt, now: now) ?? now
        if packet.port == MeshPacket.Port.nodeInfo {
            var node = NodeInfo()
            guard (try? node.readUser(packet.payload)) != nil, !node.longName.isEmpty else { return }
            names[packet.from] = node
        }
        guard packet.port == MeshPacket.Port.position, let position = try? NodePosition(packet.payload) else {
            known[packet.from]?.heard = heard
            return
        }
        let placed = Inbox.date(position.time, now: now)
        if let before = known[packet.from]?.placed, let placed, placed < before { return }
        // Others may pass along a rougher copy of your own radio's location. Yours knows better.
        if packet.from == mine, known[packet.from] != nil, (1..<32).contains(position.precisionBits) { return }
        known[packet.from] = Antenna(id: packet.from, position: position, placed: placed, heard: heard, viaInternet: packet.viaInternet)
    }
}
