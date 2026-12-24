import Foundation

/// What the map and the report list show. Nothing is deleted: anything left out is still under History.
struct ReportFilter: Equatable {
    /// Hours a report stays on the map; 0 means until you decline it.
    var keepHours = 0
    /// Categories turned off.
    var hidden: Set<Category> = []
    var signedOnly = false

    var isOn: Bool { keepHours > 0 || !hidden.isEmpty || signedOnly }

    /// A distress message is always shown, whatever is set.
    func shows(_ report: Report, at now: Date) -> Bool {
        if report.category == .sos { return true }
        if keepHours > 0, now.timeIntervalSince(report.observedAt) > Double(keepHours) * 3600 { return false }
        if hidden.contains(report.category) { return false }
        // Anyone can make a key, so only your own and your contacts' signatures count. A revoked one doesn't.
        if !signedOnly { return true }
        switch report.signer {
        case .me, .contact: return true
        case .unknown, .revoked, nil: return false
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> ReportFilter {
        ReportFilter(keepHours: defaults.integer(forKey: "keepHours"),
                     hidden: Set((defaults.stringArray(forKey: "hiddenCategories") ?? []).compactMap(Category.init)),
                     signedOnly: defaults.bool(forKey: "signedOnly"))
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(keepHours, forKey: "keepHours")
        defaults.set(hidden.map(\.rawValue), forKey: "hiddenCategories")
        defaults.set(signedOnly, forKey: "signedOnly")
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
