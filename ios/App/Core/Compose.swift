import Foundation

/// Writes the text that goes over the radio. It stays readable in any Meshtastic client.
enum Compose {
    /// Bytes, not characters: an emoji or an accented letter takes more than one.
    static let maxBytes = 165

    /// The categories a person can send. SOS isn't one: this app can't summon help.
    static let categories: [Category] = [.fire, .road, .power, .flood, .weather, .medical, .hazard, .water,
                                         .shelter, .supplies, .comms, .info]

    enum Problem: Error, Equatable {
        case empty, tooLong(Int, Int), sos, looksLikeReport, coordinatesWithoutLocation

        var message: String {
            switch self {
            case .empty: "Write something first."
            case .tooLong(let bytes, let limit): "Too long to send: \(bytes) of \(limit) bytes."
            case .sos: "This app can't send an SOS or summon help. In an emergency, call 911."
            case .looksLikeReport: "This reads as a report. Use New report instead."
            case .coordinatesWithoutLocation:
                "The description has coordinates in it. Remove them, or choose that point as the location."
            }
        }
    }

    static func bytes(_ text: String) -> Int { text.utf8.count }

    /// `#FIRE 41.60000,-93.62500 | garage`, or `#FIRE NOLOC | garage`.
    static func report(_ category: Category, description: String, at place: Coordinate?) -> String {
        let location = place.map {
            String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), $0.latitude, $0.longitude)
        } ?? "NOLOC"
        let head = "#\(category.rawValue.uppercased()) \(location)"
        let details = oneLine(description)
        return details.isEmpty ? head : "\(head) | \(details)"
    }

    /// The text to queue for a report, or why it can't be sent.
    static func checkedReport(_ category: Category, description: String, at place: Coordinate?,
                              limit: Int = maxBytes) throws -> String {
        guard !oneLine(description).isEmpty else { throw Problem.empty }
        let text = report(category, description: description, at: place)
        guard bytes(text) <= limit else { throw Problem.tooLong(bytes(text), limit) }
        // Readers take coordinates anywhere in a message, so they'd pin a report sent without a location.
        if place == nil, case .coordinate? = ReportParser().parse(text)?.location { throw Problem.coordinatesWithoutLocation }
        return text
    }

    /// The text to queue for a follow-up, or why it can't be sent.
    static func checkedFollowUp(_ followUp: FollowUp, limit: Int = maxBytes) throws -> String {
        guard !followUp.details.isEmpty else { throw Problem.empty }
        guard bytes(followUp.text) <= limit else { throw Problem.tooLong(bytes(followUp.text), limit) }
        return followUp.text
    }

    /// The text to queue for a chat message, or why it can't be sent.
    /// Chat carries no location unless the person adds one.
    static func chat(_ message: String, at place: Coordinate?) -> String {
        let text = oneLine(message)
        guard let place, !text.isEmpty else { return text }
        return String(format: "%@ @ %.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), text, place.latitude, place.longitude)
    }

    static func checkedChat(_ message: String, at place: Coordinate? = nil) throws -> String {
        let text = chat(message, at: place)
        guard !text.isEmpty else { throw Problem.empty }
        // Other apps show "#SOS" as a distress message, wherever this one would put it.
        guard text.range(of: #"^#sos(?![\p{L}\p{N}_-])"#, options: [.regularExpression, .caseInsensitive]) == nil else {
            throw Problem.sos
        }
        guard ReportParser().parse(text) == nil else { throw Problem.looksLikeReport }
        guard bytes(text) <= maxBytes else { throw Problem.tooLong(bytes(text), maxBytes) }
        return text
    }

    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}
