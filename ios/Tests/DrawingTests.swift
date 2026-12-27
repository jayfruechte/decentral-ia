import XCTest
@testable import DecentralIA

final class DrawingTests: XCTestCase {
    private let here = Coordinate(latitude: 41.6, longitude: -93.62)
    private func spots(_ n: Int) -> [Coordinate] { (1...n).map { Coordinate(latitude: 41.6, longitude: -93.62 + Double($0) / 1e4) } }

    func testUndoTakesBackAPointOrAWholeStroke() {
        var d = Drawing()
        d.tap(here, shape: .points)
        d.add(spots(3))
        XCTAssertEqual(d.points.count, 4)
        XCTAssertEqual(d.dots, [here])
        d.close()
        XCTAssertTrue(d.isArea)
        d.tap(here, shape: .points)
        XCTAssertEqual(d.points.count, 5, "A finished area takes no more points")
        d.undo()
        XCTAssertFalse(d.isArea)
        d.undo()
        XCTAssertEqual(d.points, [here])
        d.undo()
        d.undo()
        XCTAssertEqual(d, Drawing())
    }

    func testAStrokeThatClosesIsOneStep() {
        var d = Drawing()
        d.add(spots(4))
        d.closeStroke()
        XCTAssertTrue(d.isArea)
        XCTAssertEqual(d.steps, [5])
        d.undo()
        XCTAssertEqual(d, Drawing())
    }

    func testNeverPasses500Points() {
        var d = Drawing()
        d.tap(here, shape: .points)
        d.add(spots(600))
        XCTAssertEqual(d.points.count, 500)
        XCTAssertTrue(d.isFull)
        d.close()
        XCTAssertFalse(d.isArea)
    }

    func testCircle() throws {
        let half = 1609.344 / 2
        var d = Drawing()
        d.tap(here, shape: .circle)
        d.tap(Coordinate(latitude: here.latitude + half / 111_320, longitude: here.longitude), shape: .circle)
        XCTAssertTrue(d.isArea)
        XCTAssertLessThanOrEqual(d.points.count, 500)
        XCTAssertEqual(try XCTUnwrap(Drawing.radius(d.points)), half, accuracy: 1)
        for point in d.points { XCTAssertEqual(here.distance(to: point), half, accuracy: 1) }
        XCTAssertEqual(MapLine.squareMeters(d.points) / (.pi * half * half), 1, accuracy: 0.005)
        XCTAssertEqual(MapLine(name: "Perimeter", points: d.points).size, "0.50 mi radius")
        d.undo()
        XCTAssertEqual(d, Drawing())
        XCTAssertEqual(Drawing.circle(center: here, edge: here).points, [here], "It has no size yet")
    }

    func testOtherAreasHaveNoRadius() {
        let ring = Drawing.circle(center: here, edge: Coordinate(latitude: 41.61, longitude: -93.62)).points
        XCTAssertNotNil(Drawing.radius(ring))
        XCTAssertNil(Drawing.radius(Array(ring.dropFirst())))
        XCTAssertNil(Drawing.radius(ring.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude * 2) }))
    }

    func testStrokesKeepTheirCorners() {
        let corner = (0...100).map { CGPoint(x: $0, y: 0) } + (1...100).map { CGPoint(x: 100, y: $0) }
        XCTAssertEqual(Drawing.simplify(corner, room: 500), [0, 100, 200])
        let wave = (0..<5000).map { CGPoint(x: Double($0) / 5, y: 50 * sin(Double($0) / 3)) }
        let kept = Drawing.simplify(wave, room: 40)
        XCTAssertLessThanOrEqual(kept.count, 40)
        XCTAssertEqual([kept.first, kept.last], [0, 4999])
        XCTAssertEqual(Drawing.simplify(corner, room: 1), [])
        XCTAssertEqual(Drawing.simplify([.zero], room: 9), [])
        XCTAssertEqual(Drawing.simplify([.zero, .zero], room: 9), [0, 1])
    }

    func testOnlyAStrokeThatComesBackMakesAnArea() {
        let box = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 12)]
        XCTAssertTrue(Drawing.comesBack(box))
        XCTAssertFalse(Drawing.comesBack(Array(box.dropLast()) + [CGPoint(x: 0, y: 60)]))
        XCTAssertFalse(Drawing.comesBack(box.map { CGPoint(x: $0.x / 10, y: $0.y / 10) }), "A dot isn't an area")
    }

    func testSavedCirclesSurviveStorageAndSync() throws {
        let store = try Store(url: nil)
        let ring = Drawing.circle(center: here, edge: Coordinate(latitude: 41.61, longitude: -93.62)).points
        try store.save(MapLine(name: "Perimeter", points: ring))
        let saved = try XCTUnwrap(store.lines().first)
        XCTAssertTrue(saved.isArea)
        XCTAssertNotNil(Drawing.radius(saved.points))
        // Sync rounds to millionths of a degree.
        let synced = saved.points.map { Coordinate(latitude: ($0.latitude * 1e6).rounded() / 1e6, longitude: ($0.longitude * 1e6).rounded() / 1e6) }
        XCTAssertNotNil(Drawing.radius(synced))
    }
}
