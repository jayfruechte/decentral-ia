import Foundation

/// A square about 280 m across where this phone was when its radio heard something.
/// Squares and a day are all that's kept: no exact places, no times, no route, and not who was heard.
struct CoverageCell: Equatable, Hashable {
    static let height = 0.0025, width = 0.0034
    static let most = 99

    var row: Int
    var column: Int
    /// Messages that came straight from the radio that wrote them, up to 99.
    var direct = 0
    /// Messages another radio passed on, up to 99.
    var relayed = 0
    /// Usual signal-to-noise of the direct ones, in decibels.
    var signal: Double?
    /// The last day something was heard here, like "2026-12-25".
    var day = ""

    init(_ place: Coordinate) {
        row = Int((place.latitude / Self.height).rounded(.down))
        column = Int((place.longitude / Self.width).rounded(.down))
    }
    init(row: Int, column: Int) { (self.row, self.column) = (row, column) }

    var corners: [Coordinate] {
        let south = Double(row) * Self.height, west = Double(column) * Self.width
        return [(0, 0), (0, 1), (1, 1), (1, 0)].map { Coordinate(latitude: south + $0.0 * Self.height, longitude: west + $0.1 * Self.width) }
    }

    enum Strength: String, CaseIterable {
        case strong, fair, weak, relayed

        var title: String {
            switch self {
            case .strong: "Strong"
            case .fair: "Fair"
            case .weak: "Weak"
            case .relayed: "Only through another radio"
            }
        }
    }

    var strength: Strength {
        guard let signal else { return .relayed }
        return signal >= -7 ? .strong : signal >= -15 ? .fair : .weak
    }

    mutating func add(_ heard: Heard, on day: String) {
        self.day = day
        if heard.direct {
            direct = min(direct + 1, Self.most)
            let old = signal ?? heard.signal
            signal = old + (heard.signal - old) / Double(min(direct, 20))
        } else {
            relayed = min(relayed + 1, Self.most)
        }
    }

    /// What one message says about reception, right here and now.
    struct Heard: Equatable {
        var direct: Bool
        var signal: Double

        init(direct: Bool, signal: Double) { (self.direct, self.signal) = (direct, signal) }

        /// Nil when the message says nothing about here: it's old, came over the internet, or is this radio's own.
        /// `connectedFor` stands in for the time on radios that don't know what time it is, because
        /// a radio hands over what it saved while the phone was away right after connecting.
        init?(_ packet: MeshPacket, myNode: UInt32?, connectedFor: TimeInterval, now: Date) {
            guard let myNode, packet.from != myNode, packet.from != 0, !packet.viaInternet, packet.rssi != 0,
                  packet.snr.isFinite, abs(packet.snr) <= 40 else { return nil }
            if packet.receivedAt == 0 {
                guard connectedFor >= 20 else { return nil }
            } else {
                guard abs(now.timeIntervalSince1970 - Double(packet.receivedAt)) <= 20 else { return nil }
            }
            // Older radios don't say how far a message was allowed to go. Then it can't be called direct.
            direct = packet.hopStart > 0 && packet.hopStart == packet.hopLimit
            signal = Double(packet.snr)
        }
    }

    static func day(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
}
