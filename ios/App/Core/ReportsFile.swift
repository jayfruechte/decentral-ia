import Foundation

/// Reports handed to someone nearby as a file. See docs/message-format/reports-file.md.
/// Whoever made it could have changed anything in it. Only a valid companion proves anything.
struct ReportsFile: Equatable {
    static let fileExtension = "diareports"
    static let maxBytes = 5_000_000
    static let maxMessages = 5_000
    private static let format = "decentral-ia-reports"
    /// Radios without a clock report times near 1970.
    private static let earliest = 1_700_000_000.0

    struct Message: Equatable {
        var from: UInt32
        var packet: UInt32
        var heard: Date
        var text: String
        var companion: Data?
    }

    enum Failure: LocalizedError {
        case tooBig, notReports, newer

        var errorDescription: String? {
            switch self {
            case .tooBig: "This file is too big to open."
            case .notReports: "This isn't a reports file, or it's damaged."
            case .newer: "This file was made by a newer version of the app."
            }
        }
    }

    /// The sender's name for the channel. A label only.
    var channel: String
    var made: Date
    var messages: [Message]
    /// How many were left out for breaking the format's rules.
    var skipped = 0

    init(channel: String, made: Date, messages: [Message]) {
        self.channel = channel
        self.made = made
        self.messages = messages
    }

    init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw Failure.tooBig }
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], top["format"] as? String == Self.format,
              let version = Self.whole(top["version"]) else { throw Failure.notReports }
        guard version == 1 else { throw Failure.newer }
        guard let list = top["messages"] as? [Any] else { throw Failure.notReports }
        guard list.count <= Self.maxMessages else { throw Failure.tooBig }
        channel = String((top["channel"] as? String ?? "").prefix(40))
        made = Date(timeIntervalSince1970: Self.whole(top["made"]) ?? 0)
        messages = list.compactMap { item in
            guard let item = item as? [String: Any], let from = Self.number(item["from"]), let packet = Self.number(item["packet"]),
                  let heard = Self.whole(item["heard"]), heard >= Self.earliest,
                  let text = item["text"] as? String, (1...233).contains(text.utf8.count) else { return nil }
            return Message(from: from, packet: packet, heard: Date(timeIntervalSince1970: heard), text: text,
                           companion: (item["companion"] as? String).flatMap { Data(base64Encoded: $0) })
        }
        skipped = list.count - messages.count
    }

    func encoded() throws -> Data {
        let list = messages.map { message -> [String: Any] in
            var item: [String: Any] = ["from": message.from, "packet": message.packet, "text": message.text,
                                       "heard": Int64(message.heard.timeIntervalSince1970)]
            if let companion = message.companion { item["companion"] = companion.base64EncodedString() }
            return item
        }
        let top: [String: Any] = ["format": Self.format, "version": 1, "channel": channel,
                                  "made": Int64(made.timeIntervalSince1970), "messages": list]
        return try JSONSerialization.data(withJSONObject: top, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func whole(_ value: Any?) -> Double? {
        // JSON's true and false also arrive as numbers.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.rounded() == number.doubleValue, abs(number.doubleValue) < 1e12 else { return nil }
        return number.doubleValue
    }

    private static func number(_ value: Any?) -> UInt32? {
        whole(value).flatMap { $0 >= 1 && $0 <= Double(UInt32.max) ? UInt32($0) : nil }
    }

    /// What importing did, for the person to read.
    struct Outcome: Equatable {
        var added = 0
        var alreadyHere = 0
        var skipped = 0
        /// Of those added, how many have a valid signature.
        var signed = 0
    }
}
