import Foundation

/// Turns what the radio hears into saved messages and reports. No screens or Bluetooth in here.
final class Inbox {
    /// How old or vague a position may be and still answer "here".
    var limits = HereLimits()

    private let store: Store
    private var parser: ReportParser
    private var home: HomeArea
    private var positions: [UInt32: (position: NodePosition, at: Date)] = [:]

    init(store: Store, streets: StreetIndex?, home: HomeArea = .desMoines) {
        self.store = store
        self.home = home
        parser = ReportParser(streets: streets)
    }

    /// Changes which town a street corner means. Only for reports that arrive from now on.
    func use(home: HomeArea, streets: StreetIndex?, others: [(name: String, streets: StreetIndex)]) {
        self.home = home
        parser = ReportParser(streets: streets, others: others)
    }

    /// Handles one packet heard on `channel`. True if the reports changed.
    func receive(_ packet: MeshPacket, channel: RadioChannel?, now: Date = Date()) throws -> Bool {
        let heardAt = Self.date(packet.receivedAt, now: now) ?? now
        switch packet.port {
        case MeshPacket.Port.position:
            guard let position = try NodePosition(packet.payload) else { return false }
            return try note(position, from: packet.from, at: Self.date(position.time, now: now) ?? heardAt)
        case MeshPacket.Port.nodeInfo:
            var node = NodeInfo()
            try node.readUser(packet.payload)
            try store.rename(packet.from, long: node.longName, short: node.shortName)
            return !node.longName.isEmpty
        case DIA1.port:
            guard let channel, packet.channel == channel.index, packet.to == MeshPacket.broadcast else { return false }
            if let frame = RelayFrame(packet.payload) {
                return try channel.isPrivate && store.save(frame, from: packet.from, channel: channel.title, at: heardAt)
            }
            if let check = SharedCheck(packet.payload) {
                return try channel.isPrivate && store.save(check, frame: packet.payload, channel: channel.title, at: heardAt)
            }
            if let role = MemberRole(packet.payload) {
                return try channel.isPrivate && role.channel == channel.tag && store.save(role, frame: packet.payload, at: heardAt)
            }
            guard DIA1.check(packet.payload) != nil else { return false }
            try store.save(proof: packet.payload, from: packet.from, channel: channel.title)
            return try store.matchProofs(from: packet.from, channel: channel.title)
        default:
            guard let channel, packet.channel == channel.index, packet.to == MeshPacket.broadcast,
                  let text = packet.text else { return false }
            return try receive(text, packet: packet, channel: channel, heardAt: heardAt)
        }
    }

    /// What the radio already knew about another radio when we connected.
    func receive(_ node: NodeInfo, now: Date = Date()) throws {
        try store.rename(node.number, long: node.longName, short: node.shortName)
        if let position = node.position, let at = Self.date(position.time, now: now) {
            _ = try note(position, from: node.number, at: at)
        }
    }

    private func receive(_ text: String, packet: MeshPacket, channel: RadioChannel, heardAt: Date) throws -> Bool {
        var changed = false
        // One transaction, so a crash can't save the message but lose its report.
        try store.transaction {
            guard try store.save(from: packet.from, packet: packet.id, channel: channel.title, text: text,
                                 at: heardAt, radioSigned: packet.radioSigned) else { return }
            if try store.addFollowUp(ReportKey(from: packet.from, packet: packet.id), text) {
                try store.matchProofs(from: packet.from, channel: channel.title)
                changed = true
                return
            }
            guard let parsed = parser.parse(text) else { return }
            let (place, note) = placement(for: parsed.location, from: packet.from, at: heardAt)
            try store.add(Report(from: packet.from, packet: packet.id, tag: parsed.tag, details: parsed.details, text: text,
                                 observedAt: heardAt, source: packet.radioSigned ? .radioSigned : .unsigned,
                                 placement: place,
                                 saidHere: parsed.location == .here, placeNote: note))
            changed = true
            // Its companion may have arrived first.
            try store.matchProofs(from: packet.from, channel: channel.title)
        }
        return changed
    }

    /// Saves a report or follow-up this phone sent, so it shows here like any other.
    func keep(_ item: Outgoing, from node: UInt32) throws {
        let parsed = parser.parse(item.text)
        guard parsed != nil || item.kind == .followUp else { return }
        try store.transaction {
            guard try store.save(from: node, packet: item.packet, channel: item.channel, text: item.text,
                                 at: item.createdAt, radioSigned: false) else { return }
            guard let parsed else {
                try store.addFollowUp(ReportKey(from: node, packet: item.packet), item.text)
                return
            }
            let (place, note) = placement(for: parsed.location, from: node, at: item.createdAt)
            try store.add(Report(from: node, packet: item.packet, tag: parsed.tag, details: parsed.details, text: item.text,
                                 observedAt: item.createdAt, source: .unsigned, placement: place,
                                 saidHere: false, placeNote: note))
        }
        try store.matchProofs(from: node, channel: item.channel)
    }

    /// Adds reports someone nearby handed over. It never changes a message the radio heard or this phone sent,
    /// except to add a signature that proves exactly that text.
    func add(_ file: ReportsFile, channel: String, now: Date = Date()) throws -> ReportsFile.Outcome {
        var outcome = ReportsFile.Outcome(skipped: file.skipped)
        try store.transaction {
            for message in file.messages {
                let key = ReportKey(from: message.from, packet: message.packet)
                let followUp = FollowUp(DIA1.split(message.text).body), parsed = parser.parse(message.text)
                guard followUp != nil || parsed != nil else {
                    outcome.skipped += 1
                    continue
                }
                let proof = message.companion.flatMap(DIA1.check).flatMap { DIA1.matches(message.text, $0) ? $0 : nil }
                if let saved = try store.savedText(key) {
                    outcome.alreadyHere += 1
                    if saved == message.text, let proof, let frame = message.companion { try store.sign(key, proof, frame: frame) }
                    continue
                }
                guard try !store.isOutgoing(key) else {
                    outcome.alreadyHere += 1
                    continue
                }
                let heard = message.heard > now.addingTimeInterval(300) ? now : message.heard
                _ = try store.save(from: key.from, packet: key.packet, channel: channel, text: message.text, at: heard,
                                   radioSigned: false, fromFile: true)
                if let parsed {
                    // A file doesn't say where a sender was, and a position heard now can't answer for then.
                    let (place, note) = parsed.location == .here
                        ? (.needsReview("The file doesn't say where the sender was"), nil)
                        : placement(for: parsed.location, from: key.from, at: heard)
                    try store.add(Report(from: key.from, packet: key.packet, tag: parsed.tag, details: parsed.details, text: message.text,
                                         observedAt: heard, source: .unsigned, placement: place, saidHere: false, placeNote: note))
                } else {
                    try store.addFollowUp(key, message.text)
                }
                if let proof, let frame = message.companion {
                    try store.sign(key, proof, frame: frame)
                    outcome.signed += 1
                }
                outcome.added += 1
            }
        }
        return outcome
    }

    /// Marks this phone's report as signed, once its signature has reached the radio and not before.
    func keepSignature(_ item: Outgoing, from node: UInt32) throws {
        guard item.state == .sent, let companion = item.data else { return }
        try store.save(proof: companion, from: node, channel: item.channel)
        try store.matchProofs(from: node, channel: item.channel)
    }

    private func placement(for location: ParsedReport.Location, from node: UInt32, at date: Date) -> (Report.Placement, note: String?) {
        switch location {
        case .coordinate(let place): return (.placed(place), nil)
        case .crossing(_, _, let places) where places.count == 1: return (.placed(places[0]), nil)
        case .crossing(let a, let b, let places):
            let near = places.filter(home.contains)
            if near.count == 1 { return (.placed(near[0]), "Closest match. These street names also cross in another town.") }
            return (.needsReview("\(a) and \(b) cross in \(places.count) places"), nil)
        case .elsewhere(let a, let b, let map): return (.needsReview("\(a) and \(b) cross on the \(map) map, not near home"), nil)
        case .unclear: return (.needsReview("The location isn't clear"), nil)
        case .withheld: return (.needsReview("Sent without a location"), nil)
        case .here:
            guard let last = positions[node] else { return (.needsReview("The sender's radio hasn't shared a position"), nil) }
            if let problem = problem(with: last.position, measured: last.at, for: date) { return (.needsReview(problem), nil) }
            return (.placed(last.position.coordinate), nil)
        }
    }

    private func problem(with position: NodePosition, measured: Date, for date: Date) -> String? {
        if abs(date.timeIntervalSince(measured)) > TimeInterval(limits.seconds) { return "The sender's last position is too old" }
        guard let uncertainty = position.uncertainty, uncertainty <= Double(limits.meters) else {
            return "The sender's position is only approximate"
        }
        return nil
    }

    /// Text and position travel separately, so a position can answer a "here" that arrived just before it.
    private func note(_ position: NodePosition, from node: UInt32, at date: Date) throws -> Bool {
        if let last = positions[node], last.at > date { return false }
        positions[node] = (position, date)
        var changed = false
        for report in try store.reports()
        where report.from == node && report.saidHere && report.coordinate == nil
            && problem(with: position, measured: date, for: report.observedAt) == nil {
            try store.place(report.id, at: position.coordinate)
            changed = true
        }
        return changed
    }

    /// Radios without a clock send 0, and some start up in the wrong year.
    static func date(_ seconds: UInt32, now: Date) -> Date? {
        let date = Date(timeIntervalSince1970: Double(seconds))
        return seconds > 1_700_000_000 && date < now.addingTimeInterval(300) ? date : nil
    }
}
