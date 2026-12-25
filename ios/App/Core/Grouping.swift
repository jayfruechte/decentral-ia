import Foundation

/// One transmission. Row numbers can be used again after a delete, so groups are kept by this.
struct ReportKey: Hashable {
    var from: UInt32
    var packet: UInt32
}

extension Report {
    var key: ReportKey { ReportKey(from: from, packet: packet) }
    /// A distress message always stands alone.
    var canBeGrouped: Bool { category != .sos && coordinate != nil && !isDeclined }

    /// Same category, or for tags this app doesn't know, the same tag.
    func isSameKind(as other: Report) -> Bool {
        category == other.category && (category != .other || tag.lowercased() == other.tag.lowercased())
    }
}

/// Reports that may describe one incident. It only suggests: the owner decides, and every report stays as it was.
enum Grouping {
    static let meters = 250.0
    static let seconds: TimeInterval = 2 * 3600

    /// Two reports the owner said are different, in either order.
    struct Apart: Hashable {
        private var keys: Set<ReportKey>
        init(_ a: ReportKey, _ b: ReportKey) { keys = [a, b] }
    }

    /// For each report, others that may be the same incident. A group is measured from its oldest report,
    /// so a chain of near neighbors can't stretch one across town.
    static func suggestions(_ reports: [Report], apart: Set<Apart>) -> [Int64: [Report]] {
        var groups: [Int64: [Report]] = [:]
        var units: [[Report]] = []
        for report in reports.filter(\.canBeGrouped).sorted(by: { ($0.observedAt, $0.id) < ($1.observedAt, $1.id) }) {
            if let incident = report.incident { groups[incident, default: []].append(report) } else { units.append([report]) }
        }
        units = (units + groups.values).sorted { ($0[0].observedAt, $0[0].id) < ($1[0].observedAt, $1[0].id) }

        var result: [Int64: [Report]] = [:]
        for (i, unit) in units.enumerated() {
            for other in units[(i + 1)...] {
                let a = unit[0], b = other[0]
                if b.observedAt.timeIntervalSince(a.observedAt) > seconds { break } // the rest are later still
                guard a.isSameKind(as: b), let here = a.coordinate, let there = b.coordinate, here.distance(to: there) <= meters,
                      !unit.contains(where: { x in other.contains { apart.contains(Apart(x.key, $0.key)) } }) else { continue }
                for report in unit { result[report.id, default: []].append(b) }
                for report in other { result[report.id, default: []].append(a) }
            }
        }
        return result
    }
}

/// How many different sources are behind some reports. It counts keys and radios, which isn't quite people:
/// one person can have several of either.
struct SourceCount: Equatable {
    var mine = false
    /// Contacts whose signatures you recognize.
    var contacts = 0
    /// Valid signatures from keys you don't know.
    var otherSigned = 0
    /// Radios that sent only unsigned reports.
    var unsigned = 0
    /// Keys marked revoked. They add nothing.
    var revoked = 0
    /// Unsigned reports from a file. Which radio sent them is only the file maker's word, so they add nothing.
    var fromFile = 0

    init(_ reports: [Report]) {
        var known: Set<Data> = [], other: Set<Data> = [], bad: Set<Data> = [], signedRadios: Set<UInt32> = [], radios: Set<UInt32> = []
        for report in reports {
            switch (report.signer, report.signerKey) {
            case (.contact, let key?): known.insert(key)
            case (.unknown, let key?): other.insert(key)
            case (.revoked, let key?): bad.insert(key)
            case (.me, _): mine = true
            default:
                if report.isMine { mine = true } else if report.fromFile { fromFile += 1 } else { radios.insert(report.from) }
                continue
            }
            if !report.fromFile { signedRadios.insert(report.from) }
        }
        (contacts, otherSigned, revoked) = (known.count, other.count, bad.count)
        // Someone who signed one report and not another is still one source.
        unsigned = radios.subtracting(signedRadios).count
    }

    var total: Int { (mine ? 1 : 0) + contacts + otherSigned + unsigned }

    var label: String {
        let parts = [mine ? "you" : nil,
                     contacts > 0 ? "\(contacts) contact\(contacts == 1 ? "" : "s")" : nil,
                     otherSigned > 0 ? "\(otherSigned) other signed" : nil,
                     unsigned > 0 ? "\(unsigned) unsigned" : nil].compactMap { $0 }
        let sources = "\(total) source\(total == 1 ? "" : "s")" + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", "))
        let left = [revoked > 0 ? "\(revoked) revoked" : nil, fromFile > 0 ? "\(fromFile) unsigned from a file" : nil].compactMap { $0 }
        return left.isEmpty ? sources : sources + ". Not counted: " + left.joined(separator: ", ")
    }
}
