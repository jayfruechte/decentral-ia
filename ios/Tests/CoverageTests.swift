import XCTest
@testable import DecentralIA

final class CoverageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_200_000)

    private func packet(from: UInt32 = 5, ago: Double? = 1, snr: Float = -3, rssi: Int32 = -90, start: UInt32 = 3, left: UInt32 = 3, internet: Bool = false) -> MeshPacket {
        var p = MeshPacket()
        (p.from, p.snr, p.rssi, p.hopStart, p.hopLimit, p.viaInternet) = (from, snr, rssi, start, left, internet)
        p.receivedAt = ago.map { UInt32(now.timeIntervalSince1970 - $0) } ?? 0
        return p
    }
    private func heard(_ packet: MeshPacket, connectedFor: Double = 60) -> CoverageCell.Heard? { .init(packet, myNode: 1, connectedFor: connectedFor, now: now) }

    func testCountsOnlyWhatWasHeardHereAndNow() {
        XCTAssertEqual(heard(packet()), .some(heard(packet(ago: 0))!))
        XCTAssertEqual(heard(packet())?.direct, true)
        XCTAssertEqual(heard(packet(left: 2))?.direct, false, "Passed on by another radio")
        XCTAssertEqual(heard(packet(start: 0, left: 0))?.direct, false, "An older radio doesn't say")
        XCTAssertNil(heard(packet(ago: 300)), "Saved while the phone was away")
        XCTAssertNil(heard(packet(ago: nil), connectedFor: 5))
        XCTAssertNotNil(heard(packet(ago: nil), connectedFor: 30))
        XCTAssertNil(heard(packet(from: 1)), "This radio's own")
        XCTAssertNil(heard(packet(internet: true)))
        XCTAssertNil(heard(packet(rssi: 0)))
        XCTAssertNil(heard(packet(snr: .nan)))
        XCTAssertNil(CoverageCell.Heard(packet(), myNode: nil, connectedFor: 60, now: now))
    }

    func testReadsSignalFromTheRadio() throws {
        var w = ProtoWriter()
        w.fixed32(1, 5)
        w.fixed32(8, Float(-6.25).bitPattern)
        w.varint(9, 2)
        w.varint(12, UInt64(bitPattern: -101))
        w.varint(14, 1)
        w.varint(15, 3)
        let p = try MeshPacket(w.data)
        XCTAssertEqual(p.snr, -6.25)
        XCTAssertEqual(p.rssi, -101)
        XCTAssertEqual([p.hopLimit, p.hopStart], [2, 3])
        XCTAssertTrue(p.viaInternet)
    }

    func testSquares() throws {
        let place = Coordinate(latitude: 41.6003, longitude: -93.6256)
        var cell = CoverageCell(place)
        let corners = cell.corners
        XCTAssertTrue((corners[0].latitude...corners[2].latitude).contains(place.latitude))
        XCTAssertTrue((corners[0].longitude...corners[2].longitude).contains(place.longitude))
        XCTAssertEqual(corners[0].distance(to: corners[1]), 280, accuracy: 10)
        XCTAssertEqual(corners[1].distance(to: corners[2]), 280, accuracy: 10)
        cell.add(.init(direct: false, signal: 9), on: "2026-12-25")
        XCTAssertEqual(cell.strength, .relayed, "A strong relay says nothing about hearing the sender")
        cell.add(.init(direct: true, signal: -10), on: "2026-12-25")
        XCTAssertEqual(cell.strength, .fair)
        for _ in 0..<200 { cell.add(.init(direct: true, signal: 0), on: "2026-12-26") }
        XCTAssertEqual(cell.direct, 99)
        XCTAssertEqual(cell.strength, .strong)
        let store = try Store(url: nil)
        try store.save(cell)
        cell.add(.init(direct: true, signal: -18), on: "2026-12-27")
        try store.save(cell)
        XCTAssertEqual(try store.coverage(), [cell])
        try store.deleteCoverage()
        XCTAssertTrue(try store.coverage().isEmpty)
    }
}
