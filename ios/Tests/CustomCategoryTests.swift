import UIKit
import XCTest
@testable import DecentralIA

final class CustomCategoryTests: XCTestCase {
    private struct Shared: Decodable {
        struct Entry: Decodable { var tag, icon, color, name: String }
        struct Case: Decodable { var about, code: String; var categories: [Entry]? }
        var icons: [String]
        var colors: [String: String]
        var reserved: [String]
        var codes: [Case]
    }

    private func shared() throws -> Shared {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "custom-categories", withExtension: "json"))
        return try JSONDecoder().decode(Shared.self, from: Data(contentsOf: url))
    }

    private let garden = CustomCategory(tag: "GARDEN", name: "Community garden", icon: "garden", color: "green")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(_ tag: String, hoursAgo: Double = 0) -> Report {
        Report(from: 1, packet: 1, tag: tag, details: "hose", text: "#\(tag) NOLOC | hose", observedAt: now.addingTimeInterval(-hoursAgo * 3600),
               source: .unsigned, placement: .needsReview(""), saidHere: false)
    }

    func testSharedCodes() throws {
        for item in try shared().codes {
            let expected = item.categories?.map { CustomCategory(tag: $0.tag, name: $0.name, icon: $0.icon, color: $0.color) }
            let found = CustomCategory.read(item.code)
            XCTAssertEqual(found, expected, item.about)
            if let found { XCTAssertEqual(CustomCategory.read(CustomCategory.code(found)), found, item.about) }
        }
    }

    func testListsMatchTheFormatAndEveryIconExists() throws {
        let shared = try shared()
        XCTAssertEqual(CustomCategory.icons.map(\.name), shared.icons)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: CustomCategory.colors.map { ($0.name, String(format: "#%06X", $0.hex)) }), shared.colors)
        XCTAssertEqual(CustomCategory.reserved, Set(shared.reserved))
        for icon in CustomCategory.icons { XCTAssertNotNil(UIImage(systemName: icon.symbol), icon.symbol) }
        // Every tag this app reads as built in has to be reserved.
        for category in Category.allCases { XCTAssertTrue(CustomCategory.reserved.contains(category.rawValue.uppercased())) }
        for tag in CustomCategory.reserved.subtracting(["CHAT", "ALL", "OTHER", "HERE", "NOLOC"]) { XCTAssertNotEqual(Category(tag: tag), .other, tag) }
    }

    func testReportsTakeOnTheNameAndGiveItBack() {
        let plain = report("garden")
        XCTAssertEqual(plain.title, "#garden")
        let named = plain.named(by: [garden])
        XCTAssertEqual([named.title, named.symbol, named.categoryKey, named.text], ["Community garden", "leaf.fill", "GARDEN", plain.text])
        XCTAssertNotEqual(named, plain) // so the map draws its pin again
        XCTAssertTrue(named.matches("community hose"))
        XCTAssertEqual(named.named(by: []), plain)
        XCTAssertNil(report("ROAD").named(by: [garden]).custom)
    }

    /// Otherwise one message would be a report on one phone and chat on another.
    func testDefiningOneDoesNotChangeWhatIsAReport() throws {
        XCTAssertNil(ReportParser().parse("#GARDEN hose is broken"))
        let text = try Compose.checkedReport("GARDEN", description: "hose is broken", at: nil)
        XCTAssertEqual(text, "#GARDEN NOLOC | hose is broken")
        XCTAssertEqual(ReportParser().parse(text)?.tag, "GARDEN")
    }

    func testFiltersAndTimes() {
        let mine = report("GARDEN", hoursAgo: 5).named(by: [garden]), other = report("BEES", hoursAgo: 5)
        XCTAssertTrue(ReportFilter(hidden: ["other"]).shows(mine))
        XCTAssertFalse(ReportFilter(hidden: ["other"]).shows(other))
        XCTAssertFalse(ReportFilter(hidden: ["GARDEN"]).shows(mine))
        XCTAssertTrue(Lifetimes(byCategory: ["GARDEN": 3]).isExpired(mine, at: now))
        XCTAssertFalse(Lifetimes(byCategory: ["other": 3]).isExpired(mine, at: now))
        XCTAssertTrue(Lifetimes(hours: 3).isExpired(mine, at: now))
    }

    func testMergeKeepsMineUnlessReplaced() throws {
        let theirs = CustomCategory(tag: "GARDEN", name: "Garden club"), bees = CustomCategory(tag: "BEES", name: "Bees")
        XCTAssertEqual(try CustomCategory.merge([theirs, bees], into: [garden], replacing: []), [garden, bees])
        XCTAssertEqual(try CustomCategory.merge([theirs, bees], into: [garden], replacing: ["GARDEN"]), [theirs, bees])
        let full = (0..<12).map { CustomCategory(tag: "TAG\($0)", name: "n") }
        XCTAssertThrowsError(try CustomCategory.merge([bees], into: full, replacing: []))
        XCTAssertNoThrow(try CustomCategory.merge([full[3]], into: full, replacing: []))
    }

    func testSavingAndOlderSettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "CustomCategoryTests"))
        defaults.removePersistentDomain(forName: "CustomCategoryTests")
        // What build 8 saved.
        defaults.set(["road", "other"], forKey: "hiddenCategories")
        defaults.set(["fire": 6], forKey: "categoryHours")
        XCTAssertFalse(ReportFilter.load(defaults).shows(report("ROAD")))
        XCTAssertTrue(Lifetimes.load(defaults).isExpired(report("FIRE", hoursAgo: 7), at: now))
        CustomCategory.save([garden], defaults)
        XCTAssertEqual(CustomCategory.load(defaults), [garden])
        CustomCategory.save([], defaults)
        XCTAssertEqual(CustomCategory.load(defaults), [])
    }
}
