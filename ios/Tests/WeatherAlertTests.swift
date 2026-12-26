import XCTest
@testable import DecentralIA

final class WeatherAlertTests: XCTestCase {
    private struct Shared: Decodable {
        struct Case: Decodable { var name: String; var heard: Double; var message: String? }
        var alerts: [Case]
        var not_alerts: [String]
    }
    /// 2026-06-01 00:20 UTC, five minutes into the alert.
    private let heard = Date(timeIntervalSince1970: 1_780_273_200)
    private let tornado = "#WEATHER NOLOC | Tornado Warning until 8:00 PM: Dallas, Polk [SAME TOR 1520015+0045 KDMX-NWS 019049 019153]"
    private let watch = "#WEATHER NOLOC | Tornado Watch until Mon 3:15 AM: Polk, Story [SAME TOA 1520015+0800 KDMX-NWS 019153 019169]"

    private func report(_ text: String, id: Int64 = 1, at date: Date? = nil) throws -> Report {
        let parsed = try XCTUnwrap(ReportParser().parse(text))
        XCTAssertEqual(parsed.location, .withheld)
        var report = Report(from: 1, packet: UInt32(id), tag: parsed.tag, details: parsed.details, text: text, observedAt: date ?? heard,
                            source: .unsigned, placement: .needsReview("Sent without a location"), saidHere: false)
        report.id = id
        return report
    }

    func testSharedExamples() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "weather-alerts", withExtension: "json"))
        let shared = try JSONDecoder().decode(Shared.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(shared.alerts.count, 5)
        for item in shared.alerts {
            guard let message = item.message else { continue }
            let report = try report(message, at: Date(timeIntervalSince1970: item.heard))
            let alert = try XCTUnwrap(report.weatherAlert, item.name)
            XCTAssertEqual(alert.start, heard.addingTimeInterval(-300), item.name)
            XCTAssertFalse(alert.places.isEmpty, item.name)
            XCTAssertFalse(report.displayText.contains("SAME"), item.name)
        }
        for text in shared.not_alerts { XCTAssertNil(WeatherAlert(text, heard: heard), text) }
        XCTAssertNil(WeatherAlert(tornado.replacingOccurrences(of: "SAME TOR", with: "SAME RWT"), heard: heard))
    }

    func testReadsTheAlert() throws {
        let alert = try XCTUnwrap(report(tornado).weatherAlert)
        XCTAssertEqual(alert.title, "Tornado Warning")
        XCTAssertEqual(alert.end, heard.addingTimeInterval(40 * 60))
        XCTAssertEqual(alert.places, "Dallas, Polk")
        XCTAssertTrue(alert.isWarning)
        XCTAssertFalse(alert.isDrill)
        XCTAssertEqual(try report(tornado).displayText, "Tornado Warning until 8:00 PM: Dallas, Polk")
        // Signing puts an ID after the brackets.
        XCTAssertEqual(try report(tornado + " [D1:" + String(repeating: "a", count: 32) + "]").weatherAlert, alert)
        let drill = try XCTUnwrap(WeatherAlert(tornado.replacingOccurrences(of: "| T", with: "| DRILL T"), heard: heard))
        XCTAssertEqual(drill.title, "DRILL · Tornado Warning")
    }

    func testNewYear() throws {
        let newYear = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 00:00 UTC
        let late = tornado.replacingOccurrences(of: "1520015", with: "3652350")
        XCTAssertEqual(WeatherAlert(late, heard: newYear)?.start, newYear.addingTimeInterval(-600))
        let early = tornado.replacingOccurrences(of: "1520015", with: "0010005")
        XCTAssertEqual(WeatherAlert(early, heard: newYear.addingTimeInterval(-60))?.start, newYear.addingTimeInterval(300))
    }

    func testActiveOnceAndWarningsFirst() throws {
        var again = try report(tornado.replacingOccurrences(of: "Dallas, Polk", with: "Polk").replacingOccurrences(of: "019049 ", with: ""), id: 3)
        let all = try [report(watch, id: 1), report(tornado, id: 2), again]
        XCTAssertEqual(WeatherAlert.active(all, at: heard).map(\.report.id), [2, 1])
        XCTAssertEqual(WeatherAlert.active(all, at: heard.addingTimeInterval(3600)).map(\.report.id), [1])
        XCTAssertTrue(WeatherAlert.active(all, at: heard.addingTimeInterval(9 * 3600)).isEmpty)
        again.verdict = .declined
        XCTAssertTrue(WeatherAlert.active([again], at: heard).isEmpty)
        again.verdict = nil
        again.signer = .revoked("Lost phone")
        XCTAssertTrue(WeatherAlert.active([again], at: heard).isEmpty)
    }

    func testStationsNameDifferentCounties() throws {
        func copy(_ words: String, _ codes: String, _ id: Int64) throws -> Report {
            try report("#WEATHER NOLOC | Flash Flood Warning until 10:15 PM: \(words) [SAME FFW 1520015+0300 KDMX-NWS \(codes)]", id: id)
        }
        let first = try copy("Adair, Adams +3 more", "019001 019003", 1)
        XCTAssertEqual(first.weatherAlert?.places, "Adair, Adams +3 more")
        let both = WeatherAlert.active([first, try copy("Polk", "019153", 2)], at: heard)
        XCTAssertEqual(both.map(\.alert.places), ["Adair, Adams, Polk +2 more"])
        // A practice copy never joins a real one.
        let drill = try report(tornado.replacingOccurrences(of: "| T", with: "| DRILL T"), id: 4)
        XCTAssertEqual(WeatherAlert.active([drill, try report(watch, id: 5)], at: heard).map(\.report.id), [5, 4])
        XCTAssertEqual(WeatherAlert.active([drill, try report(tornado, id: 5)], at: heard).count, 2)
    }

    func testMistypedDayIsNotAnAlert() {
        XCTAssertNil(WeatherAlert(tornado.replacingOccurrences(of: "152", with: "252"), heard: heard))
    }

    func testOutlines() throws {
        let alerts = try [watch, tornado].map { try XCTUnwrap(WeatherAlert($0, heard: heard)) }
        XCTAssertEqual(AlertOutline.outlines(alerts), [
            AlertOutline(county: "019169", isWarning: false), AlertOutline(county: "019049", isWarning: true), AlertOutline(county: "019153", isWarning: true),
        ])
        XCTAssertEqual(County.all.count, 99)
        XCTAssertGreaterThan(try XCTUnwrap(County.all["019153"]).rings[0].count, 10)
    }
}
