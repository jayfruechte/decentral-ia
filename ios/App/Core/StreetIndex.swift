import Foundation

/// Street names and where they cross, built from the same OpenStreetMap data as the offline map.
struct StreetIndex {
    struct Name: Hashable {
        var direction: String?
        var base: String
        var kind: String?

        /// "SE 14th St" → southeast / 14th / street
        init?(_ text: String) {
            var words = text.lowercased()
                .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard !words.isEmpty else { return nil }
            var direction: String?, kind: String?
            if words.count > 1, let d = Self.directions[words[0]] {
                // "North Street" is a street called North, not the north part of "Street".
                if !(words.count == 2 && Self.kinds[words[1]] != nil) {
                    direction = d
                    words.removeFirst()
                }
            }
            if words.count > 1, direction == nil, let d = Self.directions[words[words.count - 1]] {
                direction = d
                words.removeLast()
            }
            if words.count > 1, let k = Self.kinds[words[words.count - 1]] {
                kind = k
                words.removeLast()
            }
            if words[0] == "st", words.count > 1 { words[0] = "saint" }
            self.direction = direction
            self.kind = kind
            base = words.map { Self.spellings[$0] ?? $0 }.joined(separator: " ")
        }

        /// Whether what someone typed could mean this street. Parts they left out are allowed.
        func couldMean(_ street: Name) -> Bool {
            base == street.base
                && (direction == nil || direction == street.direction)
                && (kind == nil || kind == street.kind)
        }

        static let directions = [
            "n": "north", "s": "south", "e": "east", "w": "west",
            "ne": "northeast", "nw": "northwest", "se": "southeast", "sw": "southwest",
            "north": "north", "south": "south", "east": "east", "west": "west", "northeast": "northeast",
            "northwest": "northwest", "southeast": "southeast", "southwest": "southwest",
        ]
        static let kinds = [
            "st": "street", "street": "street", "ave": "avenue", "av": "avenue", "avenue": "avenue",
            "rd": "road", "road": "road", "dr": "drive", "drive": "drive", "ln": "lane", "lane": "lane",
            "blvd": "boulevard", "boulevard": "boulevard", "pkwy": "parkway", "parkway": "parkway",
            "ct": "court", "court": "court", "cir": "circle", "circle": "circle", "pl": "place", "place": "place",
            "ter": "terrace", "terrace": "terrace", "trl": "trail", "trail": "trail", "way": "way",
            "hwy": "highway", "highway": "highway",
        ]
        static let spellings = [
            "first": "1st", "second": "2nd", "third": "3rd", "fourth": "4th", "fifth": "5th", "sixth": "6th",
            "seventh": "7th", "eighth": "8th", "ninth": "9th", "tenth": "10th", "jr": "junior",
            "mlk": "martin luther king junior",
        ]
    }

    private struct File: Decodable {
        var streets: [String]
        /// [street, street, latitude × 1e5, longitude × 1e5]
        var crossings: [[Int]]
    }

    private var names: [Name] = []
    private var byBase: [String: [Int]] = [:]
    private var crossings: [Int: [(other: Int, place: Coordinate)]] = [:]

    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        var ids: [Int: Int] = [:]
        for (i, text) in file.streets.enumerated() {
            guard let name = Name(text) else { continue }
            ids[i] = names.count
            byBase[name.base, default: []].append(names.count)
            names.append(name)
        }
        for row in file.crossings where row.count == 4 {
            guard let a = ids[row[0]], let b = ids[row[1]] else { continue }
            let place = Coordinate(latitude: Double(row[2]) / 1e5, longitude: Double(row[3]) / 1e5)
            crossings[a, default: []].append((b, place))
            crossings[b, default: []].append((a, place))
        }
    }

    var crossingPlaces: [Coordinate] { crossings.values.flatMap { $0.map(\.place) } }

    func isStreet(_ text: String) -> Bool { !matches(text).isEmpty }

    private func matches(_ text: String) -> [Int] {
        guard let name = Name(text) else { return [] }
        return (byBase[name.base] ?? []).filter { name.couldMean(names[$0]) }
    }

    /// Every place two typed street names could cross, best reading first.
    ///
    /// Des Moines repeats street names by direction (6th Avenue, East 6th Street, Southeast 6th Street).
    /// If someone types no direction, a street without one is the closer reading, so those win.
    /// More than one place in the result means the report needs a person to choose.
    func places(where first: String, crosses second: String) -> [Coordinate] {
        guard let a = Name(first), let b = Name(second) else { return [] }
        let seconds = Set(matches(second))
        var found: [(guesses: Int, place: Coordinate)] = []
        for one in matches(first) {
            for (two, place) in crossings[one] ?? [] where seconds.contains(two) && two != one {
                let guesses = (a.direction == nil && names[one].direction != nil ? 1 : 0)
                    + (b.direction == nil && names[two].direction != nil ? 1 : 0)
                found.append((guesses, place))
            }
        }
        guard let fewest = found.map(\.guesses).min() else { return [] }
        var places: [Coordinate] = []
        for (_, place) in found.filter({ $0.guesses == fewest })
        where !places.contains(where: { $0.distance(to: place) < 150 }) {
            places.append(place)
        }
        return places
    }
}
