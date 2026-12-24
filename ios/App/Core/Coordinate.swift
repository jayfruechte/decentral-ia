import Foundation

/// The part of the map a street corner most likely means when the same names also cross in another town.
struct HomeArea {
    var center: Coordinate
    var radius: Double

    static let desMoines = HomeArea(center: Coordinate(latitude: 41.59, longitude: -93.625), radius: 10_000)

    func contains(_ place: Coordinate) -> Bool { center.distance(to: place) <= radius }
}

struct Coordinate: Equatable, Hashable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init?(checking latitude: Double, _ longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }

    /// Meters, close enough at city scale.
    func distance(to other: Coordinate) -> Double {
        let y = (other.latitude - latitude) * 111_320
        let x = (other.longitude - longitude) * 111_320 * cos(latitude * .pi / 180)
        return (x * x + y * y).squareRoot()
    }
}
