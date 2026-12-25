import Foundation

struct ParsedReport: Equatable {
    enum Location: Equatable {
        case coordinate(Coordinate)
        /// The sender's own position, which the radio delivers separately.
        case here
        /// Two streets, and every place they could cross.
        case crossing(String, String, [Coordinate])
        /// Two streets that only cross on a map the owner added, away from home. The last part is that map's name.
        case elsewhere(String, String, String)
        case unclear
        /// The sender chose not to share one: `#POWER NOLOC | lines down`.
        case withheld
    }

    /// As typed, without the #.
    var tag: String
    var category: Category
    var location: Location
    var details: String
}

/// Tells reports from chat. A report starts with a tag and says where: `#FIRE 6th & University`.
///
/// - Known tags are reports as long as something follows them; an unclear place goes to review.
/// - Unknown tags are reports only when the place is written in a form we recognize,
///   or a bar separates place from details, so "#lunch anyone?" stays in chat.
/// - A bare hashtag is chat, except #SOS, which must never be missed.
struct ReportParser {
    /// The home map's streets.
    var streets: StreetIndex?
    /// Streets on the other maps. They can make a crossing less certain, never more.
    var others: [(name: String, streets: StreetIndex)] = []

    func parse(_ text: String) -> ParsedReport? {
        // A signed report's ID is for software, not part of what it says.
        let trimmed = DIA1.split(text).body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.firstMatch(of: /^#([\p{L}\p{N}_-]+)[:,]?(?:\s+|$)/) else { return nil }
        let tag = String(match.1)
        let category = Category(tag: tag)
        let body = String(trimmed[match.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty || category == .sos else { return nil }

        let (location, details) = locate(in: body)
        if category == .other, location == .unclear, !body.contains(" | ") { return nil }
        return ParsedReport(tag: tag, category: category, location: location, details: details)
    }

    private func locate(in body: String) -> (ParsedReport.Location, String) {
        if let match = body.firstMatch(of: /(?:^|\s|\()(-?\d{1,2}\.\d{2,})°?\s*,\s*(-?\d{1,3}\.\d{2,})°?(?=$|[\s,;.)])/),
           let lat = Double(match.1), let lon = Double(match.2), let place = Coordinate(checking: lat, lon) {
            return (.coordinate(place), Self.tidy(body[..<match.range.lowerBound], body[match.range.upperBound...]))
        }
        if let match = body.firstMatch(of: /^(?i:here)\b/) {
            return (.here, Self.tidy("", body[match.range.upperBound...]))
        }
        if let match = body.firstMatch(of: /^NOLOC\b/) {
            return (.withheld, Self.tidy("", body[match.range.upperBound...]))
        }
        return crossing(in: body) ?? (.unclear, body)
    }

    /// Finds "street & street" anywhere, taking the longest names the index knows on each side.
    private func crossing(in body: String) -> (ParsedReport.Location, String)? {
        if let streets, let found = crossing(in: body, streets) {
            guard case .crossing(let first, let second, var places) = found.0 else { return found }
            for place in others.flatMap({ $0.streets.places(where: first, crosses: second) })
            where !places.contains(where: { $0.distance(to: place) < 150 }) { places.append(place) }
            return (.crossing(first, second, places), found.1)
        }
        for other in others {
            if let (place, details) = crossing(in: body, other.streets), case .crossing(let first, let second, _) = place {
                return (.elsewhere(first, second, other.name), details)
            }
        }
        return nil
    }

    private func crossing(in body: String, _ streets: StreetIndex) -> (ParsedReport.Location, String)? {
        for joint in body.matches(of: /\s*(?:&|\/|@|\+)\s*|\s+(?i:and|at)\s+/) {
            let left = body[..<joint.range.lowerBound].split(separator: " ")
            let right = body[joint.range.upperBound...].split(separator: " ")
            for l in stride(from: min(6, left.count), to: 0, by: -1) {
                let first = left.suffix(l).joined(separator: " ")
                guard streets.isStreet(first) else { continue }
                for r in stride(from: min(6, right.count), to: 0, by: -1) {
                    let second = right.prefix(r).joined(separator: " ")
                    guard streets.isStreet(second) else { continue }
                    let places = streets.places(where: first, crosses: second)
                    guard !places.isEmpty else { continue }
                    return (.crossing(first, second, places),
                            Self.tidy(left.dropLast(l).joined(separator: " "), right.dropFirst(r).joined(separator: " ")))
                }
            }
        }
        return nil
    }

    private static func tidy(_ before: some StringProtocol, _ after: some StringProtocol) -> String {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-–—.()|"))
        let head = String(before).trimmingCharacters(in: edges)
            .replacing(/(?:^|\s)(?i:at|near|on|by)$/, with: "")
        return [head, String(after).trimmingCharacters(in: edges)].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
