import Foundation

/// A category this phone's owner named, such as #GARDEN. It changes how a tag looks here, never which messages are reports.
/// See docs/message-format/custom-categories.md.
struct CustomCategory: Hashable, Identifiable {
    var tag: String
    var name: String
    var icon = "pin"
    var color = "gray"
    var id: String { tag }
    var symbol: String { Self.icons.first { $0.name == icon }?.symbol ?? "mappin" }

    static let limit = 12
    static let prefix = "DIC1:"

    static let icons: [(name: String, symbol: String)] = [
        ("pin", "mappin"), ("food", "fork.knife"), ("garden", "leaf.fill"), ("tree", "tree.fill"), ("pet", "pawprint.fill"),
        ("tool", "wrench.fill"), ("people", "person.2.fill"), ("building", "building.2.fill"), ("school", "graduationcap.fill"),
        ("book", "book.fill"), ("heart", "heart.fill"), ("star", "star.fill"), ("flag", "flag.fill"), ("eye", "eye.fill"),
        ("phone", "phone.fill"), ("bike", "bicycle"), ("bus", "bus.fill"), ("trash", "trash.fill"), ("snow", "snowflake"),
    ]
    /// Dark enough for a white icon on top.
    static let colors: [(name: String, hex: UInt32)] = [
        ("gray", 0x545C66), ("green", 0x2E7345), ("teal", 0x15707A), ("blue", 0x1C6B9E),
        ("purple", 0x6B529E), ("pink", 0xB32B5C), ("brown", 0x7A4E2D), ("orange", 0xA85400),
    ]
    /// Built-in tags, their other spellings, and words that mean something else.
    static let reserved: Set<String> = [
        "FIRE", "ROAD", "POWER", "FLOOD", "WEATHER", "MEDICAL", "HAZARD", "WATER", "SHELTER", "SUPPLIES", "COMMS", "INFO", "SOS",
        "ROADS", "ROADBLOCK", "OUTAGE", "FLOODING", "WX", "MED", "SUPPLY", "CHAT", "ALL", "OTHER", "HERE", "NOLOC",
    ]

    enum Problem: Error, Equatable {
        case tag, taken(String), name, tooMany

        var message: String {
            switch self {
            case .tag: "The tag needs 2 to 12 letters or digits, A to Z, starting with a letter."
            case .taken(let tag): "#\(tag) is already used."
            case .name: "The name needs 1 to 40 plain characters, without | or ;. Accents and emoji count as more than one."
            case .tooMany: "You can have up to \(limit) categories. Delete one first."
            }
        }
    }

    /// A tidied copy, or why it can't be used.
    func checked() throws -> CustomCategory {
        guard tag.wholeMatch(of: /[A-Za-z][A-Za-z0-9]{1,11}/) != nil else { throw Problem.tag }
        let tag = tag.uppercased()
        guard !Self.reserved.contains(tag) else { throw Problem.taken(tag) }
        let plain = name.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: false
            case .spaceSeparator: scalar == " "
            default: scalar != "|" && scalar != ";"
            }
        }
        guard plain, (1...40).contains(name.utf8.count), name.unicodeScalars.first != " ", name.unicodeScalars.last != " " else { throw Problem.name }
        return CustomCategory(tag: tag, name: name,
                              icon: Self.icons.contains { $0.name == icon } ? icon : "pin",
                              color: Self.colors.contains { $0.name == color } ? color : "gray")
    }

    // MARK: Sharing code

    static func code(_ categories: [CustomCategory]) -> String {
        prefix + categories.map { "\($0.tag)|\($0.icon)|\($0.color)|\($0.name)" }.joined(separator: ";")
    }

    /// Nil if anything in it is wrong, so two apps never take different parts of one code.
    static func read(_ code: String) -> [CustomCategory]? {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.hasPrefix(prefix) else { return nil }
        // By scalar: a combining mark after a separator would otherwise hide it.
        let entries = code.dropFirst(prefix.count).unicodeScalars.split(separator: ";", omittingEmptySubsequences: false)
        guard entries.count <= limit else { return nil }
        var found: [CustomCategory] = []
        for entry in entries {
            let parts = entry.split(separator: "|", omittingEmptySubsequences: false).map { String($0) }
            guard parts.count == 4,
                  let category = try? CustomCategory(tag: parts[0], name: parts[3], icon: parts[1], color: parts[2]).checked(),
                  !found.contains(where: { $0.tag == category.tag }) else { return nil }
            found.append(category)
        }
        return found
    }

    /// Adds the new ones. A tag that is already here keeps the owner's version unless it's in `replacing`.
    static func merge(_ incoming: [CustomCategory], into mine: [CustomCategory], replacing: Set<String>) throws -> [CustomCategory] {
        var all = mine
        for category in incoming {
            if let i = all.firstIndex(where: { $0.tag == category.tag }) {
                if replacing.contains(category.tag) { all[i] = category }
            } else {
                all.append(category)
            }
        }
        guard all.count <= limit else { throw Problem.tooMany }
        return all
    }

    // MARK: Kept on this phone

    static func load(_ defaults: UserDefaults = .standard) -> [CustomCategory] {
        defaults.string(forKey: "customCategories").flatMap(read) ?? []
    }

    static func save(_ categories: [CustomCategory], _ defaults: UserDefaults = .standard) {
        defaults.set(categories.isEmpty ? nil : code(categories), forKey: "customCategories")
    }
}

extension Report {
    /// What filters and time on the map go by: a built-in name in lowercase, or a custom tag in capitals.
    var categoryKey: String { custom?.tag ?? category.rawValue }
    var symbol: String { custom?.symbol ?? category.symbol }

    /// Takes on the owner's name, icon and color for its tag, if there is one.
    func named(by categories: [CustomCategory]) -> Report {
        var report = self
        report.custom = category == .other ? categories.first { $0.tag == tag.uppercased() } : nil
        return report
    }
}

/// One line in a list of categories, built-in or custom.
struct CategoryChoice: Identifiable {
    var id: String
    var title: String
    var symbol: String

    init(_ category: Category) { (id, title, symbol) = (category.rawValue, category.title, category.symbol) }
    init(_ custom: CustomCategory) { (id, title, symbol) = (custom.tag, custom.name, custom.symbol) }

    /// Everything that can be filtered or expired.
    static func all(_ custom: [CustomCategory]) -> [CategoryChoice] {
        Category.allCases.filter { $0 != .sos && $0 != .other }.map(Self.init) + custom.map(Self.init) + [Self(.other)]
    }
}
