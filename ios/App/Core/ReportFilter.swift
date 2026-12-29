import Foundation

/// What the map and the report list show. Nothing is deleted: anything left out is still under History.
struct ReportFilter: Equatable {
    /// Categories turned off, by `Report.categoryKey`.
    var hidden: Set<String> = []
    var signedOnly = false
    /// Channels turned off, by name.
    var hiddenChannels: Set<String> = []
    /// Miles around `center`; 0 means anywhere.
    var miles = 0
    var center: Coordinate?

    var isOn: Bool { !hidden.isEmpty || signedOnly || !hiddenChannels.isEmpty || (miles > 0 && center != nil) }

    /// A distress message is always shown, whatever is set.
    func shows(_ report: Report) -> Bool {
        if report.category == .sos { return true }
        if hidden.contains(report.categoryKey) { return false }
        if hiddenChannels.contains(report.channel) { return false }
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
        return ReportFilter(hidden: Set(defaults.stringArray(forKey: "hiddenCategories") ?? []),
                     signedOnly: defaults.bool(forKey: "signedOnly"),
                     hiddenChannels: Set(defaults.stringArray(forKey: "hiddenChannels") ?? []),
                     miles: defaults.integer(forKey: "filterMiles"),
                     center: point.flatMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil })
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(Array(hidden), forKey: "hiddenCategories")
        defaults.set(signedOnly, forKey: "signedOnly")
        defaults.set(Array(hiddenChannels), forKey: "hiddenChannels")
        defaults.set(miles, forKey: "filterMiles")
        defaults.set(center.map { [$0.latitude, $0.longitude] }, forKey: "filterCenter")
    }
}

/// How long reports stay on the map. Expired ones are kept under History.
struct Lifetimes: Equatable {
    static let choices = [1, 3, 6, 12, 24, 72, 168]

    /// Hours for any category without its own time; 0 means until you decline it.
    var hours = 0
    /// Categories with their own time, by `Report.categoryKey`. 0 again means until you decline it.
    var byCategory: [String: Int] = [:]

    /// When a report leaves the map; nil means it stays. A distress message always stays.
    func end(of report: Report) -> Date? {
        if report.category == .sos { return nil }
        if let own = report.keepUntil { return own == .distantFuture ? nil : own }
        let hours = byCategory[report.categoryKey] ?? hours
        return hours > 0 ? report.observedAt.addingTimeInterval(Double(hours) * 3600) : nil
    }

    func isExpired(_ report: Report, at now: Date) -> Bool { end(of: report).map { $0 < now } ?? false }

    static func label(_ hours: Int) -> String {
        switch hours {
        case 0: "Until declined"
        case 1: "1 hour"
        case 24: "1 day"
        case let hours where hours % 24 == 0: "\(hours / 24) days"
        default: "\(hours) hours"
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> Lifetimes {
        Lifetimes(hours: defaults.integer(forKey: "keepHours"),
                  byCategory: defaults.dictionary(forKey: "categoryHours") as? [String: Int] ?? [:])
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(hours, forKey: "keepHours")
        defaults.set(byCategory, forKey: "categoryHours")
    }
}

/// The map as it was at an earlier moment. It uses today's reviews, pins and filters.
struct LookBack: Equatable {
    static let choices = [1, 6, 24, 168]

    /// How far back the slider reaches.
    var hours: Int { didSet { moment = max(moment, start) } }
    /// Fixed when looking back begins, so the slider doesn't creep.
    let end: Date
    var moment: Date
    var start: Date { end.addingTimeInterval(-Double(hours) * 3600) }

    /// Starts at the shortest span that reaches the oldest report, or the longest there is.
    init(_ reports: [Report], now: Date) {
        end = now
        let oldest = reports.map(\.observedAt).min() ?? now
        hours = Self.choices.first { now.addingTimeInterval(-Double($0) * 3600) <= oldest } ?? Self.choices.last!
        moment = now
    }

    /// Heard by then, and not yet expired. A distress message is always shown, so looking back can't hide one.
    func shows(_ report: Report, lifetimes: Lifetimes) -> Bool {
        report.category == .sos || (report.observedAt <= moment && !lifetimes.isExpired(report, at: moment))
    }

    mutating func step(_ part: Double) {
        moment = min(end, moment.addingTimeInterval(end.timeIntervalSince(start) * part))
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
        let text = ([title, details, self.text, senderName, note] + followUps.map(\.followUp.details)).joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}
