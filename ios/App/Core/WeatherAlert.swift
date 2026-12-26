import Foundation

/// A National Weather Service alert that a station with a weather radio passed along.
/// Anyone on the channel could have typed it, so it's never shown as verified.
/// See docs/message-format/weather-alerts.md.
struct WeatherAlert: Equatable {
    var event: String
    var start: Date
    var end: Date
    var issuer: String
    /// Six-digit county codes, as sent.
    var counties: [String]
    var isDrill: Bool
    /// How many more counties the message had no room to name.
    var more = 0

    static let names = [
        "TOR": "Tornado Warning", "SVR": "Severe Thunderstorm Warning", "FFW": "Flash Flood Warning", "EWW": "Extreme Wind Warning",
        "SQW": "Snow Squall Warning", "TOA": "Tornado Watch", "SVA": "Severe Thunderstorm Watch", "FFA": "Flash Flood Watch",
        "FLW": "Flood Warning", "FLA": "Flood Watch", "BZW": "Blizzard Warning", "WSW": "Winter Storm Warning", "WSA": "Winter Storm Watch",
        "HWW": "High Wind Warning", "HWA": "High Wind Watch", "DSW": "Dust Storm Warning", "SVS": "Severe Weather Statement",
        "FFS": "Flash Flood Statement", "FLS": "Flood Statement", "SPS": "Special Weather Statement", "CDW": "Civil Danger Warning",
        "CEM": "Civil Emergency Message", "EVI": "Evacuation Immediate", "SPW": "Shelter in Place Warning",
        "HMW": "Hazardous Materials Warning", "NUW": "Nuclear Power Plant Warning", "RHW": "Radiological Hazard Warning",
        "FRW": "Fire Warning", "LEW": "Law Enforcement Warning", "LAE": "Local Area Emergency", "TOE": "911 Telephone Outage",
        "CAE": "Child Abduction Emergency", "EAN": "National Emergency Message",
    ]
    static let tests: Set = ["RWT", "RMT", "NPT", "DMO"]

    /// The same alert, whoever sent it and whichever counties they passed along.
    var key: String { "\(isDrill)/\(event)/\(Int(start.timeIntervalSince1970))/\(Int(end.timeIntervalSince(start)))/\(issuer)" }
    var title: String { (isDrill ? "DRILL · " : "") + (Self.names[event] ?? "Weather alert (\(event))") }
    /// Something is happening or about to. Watches and statements are less urgent.
    var isWarning: Bool { title.hasSuffix("Warning") || event == "EVI" }

    /// Names of the counties we know. Codes elsewhere are left out.
    var places: String {
        let names = counties.compactMap { County.all[$0]?.name }.joined(separator: ", ")
        return more > 0 && !names.isEmpty ? "\(names) +\(more) more" : names
    }

    /// Stations name different counties of the same alert.
    func combined(with other: WeatherAlert) -> WeatherAlert {
        var all = self
        all.counties = Set(counties).union(other.counties).sorted()
        all.more = [self, other].map { $0.more - Set(all.counties).subtracting($0.counties).count }.reduce(0, max)
        return all
    }

    /// `text` is a report without any `[D1:…]`.
    init?(_ text: String, heard: Date) {
        guard text.uppercased().hasPrefix("#WEATHER "), text.hasSuffix("]"),
              let match = text.firstMatch(of: /\ \[SAME ([A-Z]{3}) (\d{3})(\d{2})(\d{2})\+(\d{2})([0-5]\d) (\S{1,8})((?: \d{6}){1,31})\]$/),
              let day = Int(match.2), let hour = Int(match.3), let minute = Int(match.4),
              let hours = Int(match.5), let minutes = Int(match.6), hours + minutes > 0,
              let start = Self.start(day: day, hour: hour, minute: minute, near: heard),
              // Nobody passes along an alert from another day. It's mistyped or made up.
              abs(start.timeIntervalSince(heard)) <= 86400 else { return nil }
        event = String(match.1)
        guard !Self.tests.contains(event) else { return nil }
        self.start = start
        end = start.addingTimeInterval(Double(hours * 60 + minutes) * 60)
        issuer = String(match.7)
        // A first digit other than 0 means part of a county. Show the whole one.
        counties = match.8.split(separator: " ").map { "0" + $0.dropFirst() }
        isDrill = text.contains("| DRILL ")
        if let left = text[..<match.range.lowerBound].firstMatch(of: /\+(\d{1,2}) more$/) { more = Int(left.1) ?? 0 }
    }

    /// The year isn't sent. Take the one that puts the start closest to when it was heard.
    private static func start(day: Int, hour: Int, minute: Int, near heard: Date) -> Date? {
        guard 1...366 ~= day, hour < 24, minute < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let year = calendar.component(.year, from: heard)
        return (year - 1...year + 1).compactMap { year in
            calendar.date(from: DateComponents(year: year, month: 1, day: 1)).map {
                $0.addingTimeInterval(Double((day - 1) * 1440 + hour * 60 + minute) * 60)
            }.flatMap { calendar.component(.year, from: $0) == year ? $0 : nil }
        }
        .min { abs($0.timeIntervalSince(heard)) < abs($1.timeIntervalSince(heard)) }
    }

    /// `#WEATHER NOLOC | Tornado Warning until 8:00 PM: Polk [SAME …]` without the parts meant for software.
    static func words(_ text: String) -> String {
        guard let part = text.range(of: " [SAME ", options: .backwards) else { return text }
        let words = text[..<part.lowerBound]
        return String(words.range(of: " | ").map { words[$0.upperBound...] } ?? words)
    }

    /// Alerts in effect, each once. Real ones first, then the most urgent.
    static func active(_ reports: [Report], at now: Date) -> [(alert: WeatherAlert, report: Report)] {
        var found: [(alert: WeatherAlert, report: Report)] = []
        for report in reports where !report.isDeclined {
            if case .revoked? = report.signer { continue }
            guard let alert = report.weatherAlert, alert.end > now else { continue }
            if let i = found.firstIndex(where: { $0.alert.key == alert.key }) {
                found[i].alert = found[i].alert.combined(with: alert)
            } else {
                found.append((alert, report))
            }
        }
        return found.sorted {
            if $0.alert.isDrill != $1.alert.isDrill { return !$0.alert.isDrill }
            return $0.alert.isWarning != $1.alert.isWarning ? $0.alert.isWarning : $0.alert.end < $1.alert.end
        }
    }
}

extension Report {
    var weatherAlert: WeatherAlert? { category == .weather ? WeatherAlert(DIA1.split(text).body, heard: observedAt) : nil }
}

/// Iowa's county outlines. © OpenStreetMap contributors, ODbL 1.0.
struct County: Decodable {
    var name: String
    /// Longitude first.
    var rings: [[[Double]]]

    static let all: [String: County] = {
        guard let url = Bundle.main.url(forResource: "counties", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: County].self, from: data)) ?? [:]
    }()
}

/// A county to outline on the map, once, in its most urgent color.
struct AlertOutline: Equatable {
    var county: String
    var isWarning: Bool

    static func outlines(_ alerts: [WeatherAlert]) -> [AlertOutline] {
        let warned = Set(alerts.filter(\.isWarning).flatMap(\.counties))
        let watched = Set(alerts.filter { !$0.isWarning }.flatMap(\.counties)).subtracting(warned)
        // Warnings last, so a shared border stays red.
        return watched.sorted().map { AlertOutline(county: $0, isWarning: false) } + warned.sorted().map { AlertOutline(county: $0, isWarning: true) }
    }
}
