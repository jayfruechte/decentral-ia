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
