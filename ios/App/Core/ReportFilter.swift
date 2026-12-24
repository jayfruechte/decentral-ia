import Foundation

/// What the map and the report list show. Nothing is deleted: anything left out is still under History.
struct ReportFilter: Equatable {
    /// Hours a report stays on the map; 0 means until you decline it.
    var keepHours = 0
    /// Categories turned off.
    var hidden: Set<Category> = []
    var signedOnly = false
    /// Miles around `center`; 0 means anywhere.
    var miles = 0
    var center: Coordinate?

    var isOn: Bool { keepHours > 0 || !hidden.isEmpty || signedOnly || (miles > 0 && center != nil) }

    /// A distress message is always shown, whatever is set.
    func shows(_ report: Report, at now: Date) -> Bool {
        if report.category == .sos { return true }
        if keepHours > 0, now.timeIntervalSince(report.observedAt) > Double(keepHours) * 3600 { return false }
        if hidden.contains(report.category) { return false }
        // A report with no location can't be measured, so it stays.
        if miles > 0, let center, let place = report.coordinate, center.distance(to: place) > Double(miles) * 1609.344 { return false }
        // Anyone can make a key, so only your own and your contacts' signatures count. A revoked one doesn't.
        if !signedOnly { return true }
        switch report.signer {
        case .me, .contact: return true
        case .unknown, .revoked, nil: return false
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> ReportFilter {
        let point = defaults.array(forKey: "filterCenter") as? [Double]
        return ReportFilter(keepHours: defaults.integer(forKey: "keepHours"),
                     hidden: Set((defaults.stringArray(forKey: "hiddenCategories") ?? []).compactMap(Category.init)),
                     signedOnly: defaults.bool(forKey: "signedOnly"),
                     miles: defaults.integer(forKey: "filterMiles"),
                     center: point.flatMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil })
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(keepHours, forKey: "keepHours")
        defaults.set(hidden.map(\.rawValue), forKey: "hiddenCategories")
        defaults.set(signedOnly, forKey: "signedOnly")
        defaults.set(miles, forKey: "filterMiles")
        defaults.set(center.map { [$0.latitude, $0.longitude] }, forKey: "filterCenter")
    }
}

/// How good a sender's position has to be before it answers their "HERE".
struct HereLimits: Equatable {
    static let ages = [30, 60, 120, 300]
    static let distances = [50, 100, 250, 500]

    var seconds = 60
    var meters = 100

    static func load(_ defaults: UserDefaults = .standard) -> HereLimits {
        let seconds = defaults.integer(forKey: "hereSeconds"), meters = defaults.integer(forKey: "hereMeters")
        return HereLimits(seconds: ages.contains(seconds) ? seconds : 60, meters: distances.contains(meters) ? meters : 100)
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(seconds, forKey: "hereSeconds")
        defaults.set(meters, forKey: "hereMeters")
    }
}

extension Report {
    /// Every word typed has to appear somewhere in the report.
    func matches(_ query: String) -> Bool {
        let text = [title, details, self.text, senderName, note].joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}
