import Foundation

/// A hospital, fire station and so on, from the same OpenStreetMap data as the map.
/// It says the place exists. It never says it's open, staffed or has supplies.
struct UsefulPlace: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable, CaseIterable, Identifiable {
        case hospital, fireStation = "fire_station", pharmacy, library, drinkingWater = "drinking_water"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .hospital: "Hospital"
            case .fireStation: "Fire station"
            case .pharmacy: "Pharmacy"
            case .library: "Library"
            case .drinkingWater: "Drinking water"
            }
        }
        var plural: String {
            switch self {
            case .hospital: "Hospitals"
            case .fireStation: "Fire stations"
            case .pharmacy: "Pharmacies"
            case .library: "Libraries"
            case .drinkingWater: "Drinking water"
            }
        }
        /// None of these look like a report's symbol.
        var symbol: String {
            switch self {
            case .hospital: "h.square.fill"
            case .fireStation: "light.beacon.max.fill"
            case .pharmacy: "pills.fill"
            case .library: "books.vertical.fill"
            case .drinkingWater: "spigot.fill"
            }
        }
        var caution: String {
            switch self {
            case .hospital: "Not every hospital has an emergency room."
            case .fireStation: "Crews may be out, and some stations aren't always staffed."
            case .pharmacy, .library: "Hours aren't shown."
            case .drinkingWater: "Outdoor taps and fountains are often shut off in winter. In a water emergency, the water may not be safe."
            }
        }
    }

    var kind: Kind
    var name: String?
    var lat: Double
    var lon: Double
    var address: String?
    var phone: String?
    /// When the map data was current. Filled in from the file it came in.
    var date: String?

    var id: Self { self }
    var title: String { name ?? kind.title }
    var coordinate: Coordinate { Coordinate(latitude: lat, longitude: lon) }
    /// Digits only, so nothing else in the map data can end up in a link.
    var phoneLink: URL? {
        guard let digits = phone?.filter({ $0.isASCII && $0.isNumber }), (10...15).contains(digits.count) else { return nil }
        // Without a country code it's a local number, and only a ten-digit one is sure to be complete.
        if phone?.trimmingCharacters(in: .whitespaces).hasPrefix("+") == true { return URL(string: "tel:+\(digits)") }
        return URL(string: digits.count == 11 && digits.hasPrefix("1") ? "tel:+\(digits)" : "tel:\(digits)")
    }
}

struct UsefulPlaces: Equatable {
    var places: [UsefulPlace] = []

    private struct File: Decodable {
        var dataDate: String
        var places: [UsefulPlace]
    }

    init() {}
    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        let date = (try? Date(file.dataDate, strategy: .iso8601)).map { $0.formatted(date: .abbreviated, time: .omitted) }
        places = file.places.map {
            var place = $0
            place.date = date
            return place
        }
    }

    /// Several maps together. A place on two of them is listed once.
    init(_ maps: [UsefulPlaces]) {
        var seen: Set<UsefulPlace> = []
        places = maps.flatMap(\.places).filter {
            var place = $0
            place.date = nil
            return seen.insert(place).inserted
        }
    }

    /// Closest first.
    func nearest(to center: Coordinate, _ kinds: Set<UsefulPlace.Kind>) -> [(place: UsefulPlace, miles: Double)] {
        places.filter { kinds.contains($0.kind) }
            .map { ($0, MapLine.miles([center, $0.coordinate])) }.sorted { $0.1 < $1.1 }
    }

    static let bundled: UsefulPlaces = {
        guard let url = MapPackage.url("useful.json"), let data = try? Data(contentsOf: url),
              let places = try? UsefulPlaces(json: data) else { return UsefulPlaces() }
        return places
    }()
}
