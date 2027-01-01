import XCTest
@testable import DecentralIA

final class RadioSearchTests: XCTestCase {
    private let a = UUID(), b = UUID()

    func testListsARadioAnotherAppHolds() {
        var search = RadioSearch()
        search.connected([a: "Held"])
        XCTAssertEqual(search.list, [FoundRadio(id: a, name: "Held", strength: nil, inUse: true)])
    }

    func testARadioLetGoStaysListedAndCanBeHeardAgain() {
        var search = RadioSearch()
        search.connected([a: "Held"])
        search.connected([:])
        XCTAssertEqual(search.list, [FoundRadio(id: a, name: "Held", strength: nil)])
        search.heard(a, name: "Held", strength: -60)
        XCTAssertEqual(search.list, [FoundRadio(id: a, name: "Held", strength: -60)])
    }

    func testARadioTakenDuringTheSearchIsMarkedOnce() {
        var search = RadioSearch()
        search.heard(a, name: "Mine", strength: -50)
        search.connected([a: "Mine"])
        XCTAssertEqual(search.list, [FoundRadio(id: a, name: "Mine", strength: -50, inUse: true)])
        search.heard(a, name: "Mine", strength: -55)
        XCTAssertEqual(search.list, [FoundRadio(id: a, name: "Mine", strength: -55, inUse: true)])
    }

    func testListsByName() {
        var search = RadioSearch()
        search.heard(a, name: "Zulu", strength: -50)
        search.connected([b: "Alpha"])
        XCTAssertEqual(search.list.map(\.name), ["Alpha", "Zulu"])
    }
}
