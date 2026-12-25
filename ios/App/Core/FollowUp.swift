import Foundation

/// News about a report already sent: `Ended FIRE @!da5a1234-9f8e7d6c | Fire's out`.
/// See docs/message-format/follow-ups.md. It never moves a pin, changes a review or takes a report off the map.
struct FollowUp: Equatable {
    enum Word: String { case update = "Update", ended = "Ended" }

    enum Target: Equatable {
        /// The first eight bytes of a signed report's ID, as hex.
        case report(String)
        case transmission(ReportKey)

        var text: String {
            switch self {
            case .report(let id): id
            case .transmission(let key): String(format: "!%08x-%08x", key.from, key.packet)
            }
        }
    }

    var word: Word
    /// The report's tag, for people reading in another app. The report's own tag is what counts.
    var tag: String
    var target: Target
    var details: String

    /// Reads text without its signature suffix. Nil for anything not written exactly this way.
    init?(_ body: String) {
        guard let match = body.wholeMatch(of: /(Update|Ended) ([\p{L}\p{N}_-]+) @(?:([0-9a-f]{16})|!([0-9a-f]{8})-([0-9a-f]{8})) \| (.+)/),
              let word = Word(rawValue: String(match.1)) else { return nil }
        details = match.6.trimmingCharacters(in: .whitespaces)
        guard !details.isEmpty else { return nil }
        self.word = word
        tag = String(match.2)
        if let id = match.3 {
            target = .report(String(id))
        } else if let from = match.4.flatMap({ UInt32($0, radix: 16) }), let packet = match.5.flatMap({ UInt32($0, radix: 16) }) {
            target = .transmission(ReportKey(from: from, packet: packet))
        } else {
            return nil
        }
    }

    init(_ word: Word, on report: Report, details: String) {
        self.word = word
        tag = report.tag
        target = report.reportID.map { .report(String($0.prefix(16))) } ?? .transmission(report.key)
        self.details = Compose.oneLine(details)
    }

    var text: String { "\(word.rawValue) \(tag) @\(target.text) | \(details)" }

    /// One as heard, with what this phone knows about who sent it.
    struct Entry: Equatable, Identifiable {
        var followUp: FollowUp
        var key: ReportKey
        var channel: String
        var at: Date
        var senderName: String
        var signerKey: Data?
        var signer: Signer?
        /// Its own signed ID, so one sent twice counts once.
        var signedID: String?
        /// Set when this phone sent it.
        var delivery: OutgoingState?
        var fromFile = false
        /// The other transmissions of the same signed follow-up.
        var repeats: [ReportKey] = []

        var id: ReportKey { key }
    }

    /// Puts each follow-up with its report. Any without exactly one match is left out, and stays in the chat.
    static func attach(_ entries: [Entry], to reports: [Report]) -> [Report] {
        guard !entries.isEmpty else { return reports }
        struct Place: Hashable { var channel, id: String }
        var signed: [Place: [Int]] = [:], claimed: [Place: [Int]] = [:], sent: [ReportKey: Int] = [:]
        for (i, report) in reports.enumerated() where report.category != .sos {
            for key in [report.key] + report.repeats { sent[key] = i }
            if let id = report.reportID {
                signed[Place(channel: report.channel, id: String(id.prefix(16))), default: []].append(i)
            } else if let id = DIA1.split(report.text).reportID {
                claimed[Place(channel: report.channel, id: String(id.prefix(16))), default: []].append(i)
            }
        }
        var reports = reports
        var seen: [String: (report: Int, entry: Int)] = [:]
        for entry in entries.sorted(by: { $0.at < $1.at }) {
            let index: Int?
            switch entry.followUp.target {
            case .report(let id):
                let place = Place(channel: entry.channel, id: id)
                let matches = signed[place] ?? claimed[place] ?? []
                index = matches.count == 1 ? matches[0] : nil
            case .transmission(let key):
                index = sent[key].flatMap { reports[$0].channel == entry.channel ? $0 : nil }
            }
            guard let index else { continue }
            if let id = entry.signedID {
                if let first = seen[id] {
                    reports[first.report].followUps[first.entry].repeats.append(entry.key)
                    continue
                }
                seen[id] = (index, reports[index].followUps.count)
            }
            reports[index].followUps.append(entry)
        }
        return reports
    }
}

extension Report {
    /// A word on who a follow-up came from. The same radio number proves nothing, so it isn't mentioned as if it did.
    func author(of entry: FollowUp.Entry) -> String {
        if entry.delivery != nil || entry.signer == .me { return "You" }
        guard let key = entry.signerKey else { return entry.fromFile ? "Unsigned, from a file" : "Unsigned · \(entry.senderName)" }
        let name = switch entry.signer {
        case .contact(let name): name
        case .revoked(let name): "Revoked key (was \(name))"
        default: "Unknown signer"
        }
        guard let signerKey else { return name }
        return key == signerKey ? "\(name) · signed the report too" : "\(name) · not the report's signer"
    }

    /// Someone said it's over. That's a claim, not a decision.
    var saidEnded: Bool { followUps.contains { $0.followUp.word == .ended } }

    /// Whether a person can add to it from this phone.
    var takesFollowUps: Bool { category != .sos && !isDeclined }
}
