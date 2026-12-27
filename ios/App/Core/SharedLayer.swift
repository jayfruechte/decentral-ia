import CryptoKit
import Foundation

/// Drawings someone chose to hand over as a file. See docs/message-format/shared-layers.md.
/// The signature shows the file wasn't changed. It doesn't show that what's in it is true.
struct SharedLayer: Equatable {
    static let fileExtension = "dialayer"
    static let maxBytes = 2_000_000
    static let maxItems = 200
    static let maxPoints = 20_000
    static let maxName = 60
    private static let format = "decentral-ia-layer"
    private static let domain = Data("Decentral IA layer v1\0".utf8)

    struct Item: Equatable {
        var kind: String
        var title: String
        /// Millionths of a degree, latitude first.
        var points: [[Int]]

        var isNote: Bool { kind == "note" }
        var coordinates: [Coordinate] { points.map(Sync.place) }
        var isArea: Bool { !isNote && MapLine.isArea(coordinates) }
        var kindName: String { isNote ? "Note" : isArea ? "Area" : "Line" }

        /// Lengths are in code points, as on the desktop: an emoji can be several.
        var isUsable: Bool {
            guard SharedLayer.isText(title, most: isNote ? 500 : 100), points.allSatisfy(Sync.isPoint) else { return false }
            return isNote ? points.count == 1 : kind == "line" && (2...500).contains(points.count) && Set(points).count > 1
        }
    }

    enum Failure: LocalizedError {
        case tooBig, notLayer, newer, changed, badContent

        var errorDescription: String? {
            switch self {
            case .tooBig: "This file is too big to open."
            case .notLayer: "This isn't a layer file, or it's damaged."
            case .newer: "This file was made by a newer version of the app."
            case .changed: "This file was changed or damaged after it was made. Ask for it again."
            case .badContent: "This layer breaks the format's rules, so it can't be used."
            }
        }
    }

    /// The same for every version of one layer from one person.
    var id: String
    /// Unix seconds. A later version has a higher one.
    var revision: Int
    var name: String
    var items: [Item]

    var made: Date { Date(timeIntervalSince1970: Double(revision)) }

    /// "2 notes, 1 line".
    var contents: String { Self.contents(items) }
    static func contents(_ items: [Item]) -> String {
        ["Note", "Line", "Area"].compactMap { kind in
            let count = items.filter { $0.kindName == kind }.count
            return count == 0 ? nil : "\(count) \(kind.lowercased())\(count == 1 ? "" : "s")"
        }.joined(separator: ", ")
    }

    var isUsable: Bool {
        Sync.isUID(id) && (1_700_000_000...99_999_999_999).contains(revision) && Self.isText(name, most: Self.maxName)
            && (1...Self.maxItems).contains(items.count) && items.allSatisfy(\.isUsable)
            && items.reduce(0) { $0 + $1.points.count } <= Self.maxPoints
    }

    private static func isText(_ text: String, most: Int) -> Bool {
        text.unicodeScalars.count <= most && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Files

    /// A file whose signature checked out.
    struct Signed: Equatable {
        var publicKey: Data
        /// Exactly what was signed.
        var content: Data
        var layer: SharedLayer
    }

    static func open(_ file: Data) throws -> Signed {
        guard file.count <= maxBytes else { throw Failure.tooBig }
        guard let top = try? JSONSerialization.jsonObject(with: file) as? [String: Any], top["format"] as? String == format,
              let version = whole(top["version"]) else { throw Failure.notLayer }
        guard version == 1 else { throw Failure.newer }
        func bytes(_ field: String) -> Data? { (top[field] as? String).flatMap { Data(base64Encoded: $0) } }
        // Checked before anything in it is read.
        guard let publicKey = bytes("key"), let content = bytes("content"), let signature = bytes("signature"),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: domain + content) else { throw Failure.changed }
        guard let layer = SharedLayer(content: content) else { throw Failure.badContent }
        return Signed(publicKey: publicKey, content: content, layer: layer)
    }

    /// The file that carries these exact bytes.
    static func seal(_ content: Data, key: Curve25519.Signing.PrivateKey) throws -> Data {
        guard SharedLayer(content: content) != nil else { throw Failure.badContent }
        let file = try JSONSerialization.data(withJSONObject: [
            "format": format, "version": 1, "key": key.publicKey.rawRepresentation.base64EncodedString(),
            "content": content.base64EncodedString(), "signature": try key.signature(for: domain + content).base64EncodedString(),
        ], options: [.sortedKeys, .withoutEscapingSlashes])
        guard file.count <= maxBytes else { throw Failure.tooBig }
        return file
    }

    func encoded() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "layer": id, "revision": revision, "name": name,
            "items": items.map { ["kind": $0.kind, "title": $0.title, "points": $0.points] as [String: Any] },
        ] as [String: Any], options: [.sortedKeys, .withoutEscapingSlashes])
    }

    init(id: String, revision: Int, name: String, items: [Item]) {
        (self.id, self.revision, self.name, self.items) = (id, revision, name, items)
    }

    /// Nil if anything breaks a rule.
    init?(content: Data) {
        guard let top = try? JSONSerialization.jsonObject(with: content) as? [String: Any], let id = top["layer"] as? String,
              let revision = Self.whole(top["revision"]), let name = top["name"] as? String, let list = top["items"] as? [Any],
              list.count <= Self.maxItems else { return nil }
        let items = list.compactMap { item -> Item? in
            guard let item = item as? [String: Any], let kind = item["kind"] as? String, let title = item["title"] as? String,
                  let points = item["points"] as? [[Any]] else { return nil }
            let whole = points.map { $0.compactMap(Self.whole) }
            guard zip(points, whole).allSatisfy({ $0.count == $1.count }) else { return nil }
            return Item(kind: kind, title: title, points: whole)
        }
        self.init(id: id, revision: revision, name: name, items: items)
        guard items.count == list.count, isUsable else { return nil }
    }

    /// JSON's true and false also arrive as numbers.
    private static func whole(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), !CFNumberIsFloatType(number) else { return nil }
        return Int(exactly: number)
    }
}

/// Someone else's layer, kept on this phone. It's never part of the private map, sync or reports.
struct HeldLayer: Identifiable, Equatable {
    struct ID: Hashable {
        var publicKey: Data
        var layer: String
    }

    var publicKey: Data
    var layer: SharedLayer
    var isHidden = false
    var id: ID { ID(publicKey: publicKey, layer: layer.id) }
}

/// How an opened file compares with what's here.
enum LayerNews: Equatable {
    case new, update, same, older, differs, mine

    var canAdd: Bool { self == .new || self == .update || self == .differs }
    var explanation: String? {
        switch self {
        case .new: nil
        case .update: "Newer than the one you have. Adding it replaces yours."
        case .same: "You already have this one."
        case .older: "You already have a newer one, so there's nothing to add."
        case .differs: "You have this layer from the same moment, but it's different. Replace yours only if you know why."
        case .mine: "This is a layer you made."
        }
    }
}

/// A layer the owner shares, and which of their drawings they picked for it.
struct MyLayer: Identifiable, Equatable {
    var id: String
    var name: String
    /// Sync IDs. They never leave this phone in a layer.
    var picks: [String]
    var made: Date
}

enum LayerProblem: LocalizedError {
    case name, nothing, tooMuch, full, gone

    var errorDescription: String? {
        switch self {
        case .name: "Enter a name of up to 60 characters."
        case .nothing: "Pick at least one drawing. One you picked may have been deleted."
        case .tooMuch: "That's too much for one layer. Pick fewer drawings."
        case .full: "You have 50 shared layers. Remove one first."
        case .gone: "This layer no longer exists."
        }
    }
}
