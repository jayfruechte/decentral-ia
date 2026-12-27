import CoreGraphics
import Foundation

/// A path being drawn: points from taps, freehand strokes, or one circle.
/// It's saved as an ordinary line of at most 500 points, so older versions and sync can read it.
struct Drawing: Equatable {
    enum Shape: String, CaseIterable, Identifiable {
        case points = "Points", freehand = "Freehand", circle = "Circle"
        var id: Self { self }
    }

    static let most = 500
    private static let sides = 72

    private(set) var points: [Coordinate] = []
    /// How many points there were after each action, so Undo takes back a whole stroke.
    private(set) var steps: [Int] = []

    var isArea: Bool { MapLine.isArea(points) }
    var isFull: Bool { points.count >= Self.most }

    /// Corners placed one at a time. Dots along a stroke or a circle would hide it.
    var dots: [Coordinate] {
        zip([0] + steps, steps).filter { $1 - $0 == 1 }.map { points[$1 - 1] }
    }

    mutating func add(_ more: [Coordinate]) {
        let fits = more.prefix(Self.most - points.count)
        guard !fits.isEmpty, !isArea else { return }
        points += fits
        steps.append(points.count)
    }

    /// A tap: the next corner, or the edge of a circle whose center is already set.
    mutating func tap(_ place: Coordinate, shape: Shape) {
        if shape == .circle, points.count == 1 { self = .circle(center: points[0], edge: place) } else { add([place]) }
    }

    mutating func close() {
        if points.count >= 3, let first = points.first { add([first]) }
    }

    /// Makes the last stroke also the one that closes the shape, so Undo takes back both.
    mutating func closeStroke() {
        let before = steps.count
        close()
        if steps.count > before { steps.remove(at: before - 1) }
    }

    mutating func undo() {
        _ = steps.popLast()
        points = Array(points.prefix(steps.last ?? 0))
    }

    static func circle(center: Coordinate, edge: Coordinate) -> Drawing {
        let radius = center.distance(to: edge)
        guard radius >= 1 else { return Drawing(points: [center], steps: [1]) }
        let east = 111_320 * cos(center.latitude * .pi / 180)
        var points = (0..<sides).map { side in
            let angle = 2 * Double.pi * Double(side) / Double(sides)
            return Coordinate(latitude: center.latitude + radius * cos(angle) / 111_320, longitude: center.longitude + radius * sin(angle) / east)
        }
        points.append(points[0])
        return Drawing(points: points, steps: [points.count])
    }

    /// In meters. Nil when it isn't one of our circles.
    static func radius(_ points: [Coordinate]) -> Double? {
        guard points.count == sides + 1, MapLine.isArea(points) else { return nil }
        let across = points[sides / 2]
        let center = Coordinate(latitude: (points[0].latitude + across.latitude) / 2, longitude: (points[0].longitude + across.longitude) / 2)
        let radius = center.distance(to: points[0])
        return points.allSatisfy { abs(center.distance(to: $0) - radius) < radius / 100 } ? radius : nil
    }

    // MARK: Strokes, in screen points

    /// Which points of a stroke to keep, at most `room` of them, so it moves by no more than `slack` (Douglas-Peucker).
    static func simplify(_ stroke: [CGPoint], room: Int, slack: Double = 2) -> [Int] {
        guard stroke.count > 1, room > 1 else { return [] }
        var slack = slack
        var kept = keep(stroke, slack)
        while kept.count > room {
            slack *= 1.5
            kept = keep(stroke, slack)
        }
        return kept
    }

    private static func keep(_ stroke: [CGPoint], _ slack: Double) -> [Int] {
        var kept: Set = [0, stroke.count - 1]
        var spans = [(0, stroke.count - 1)]
        while let (from, to) = spans.popLast() {
            let a = stroke[from], dx = stroke[to].x - a.x, dy = stroke[to].y - a.y
            let size = dx * dx + dy * dy
            var far = slack, at: Int?
            for i in from + 1..<max(to, from + 1) {
                let x = stroke[i].x - a.x, y = stroke[i].y - a.y
                let t = size > 0 ? max(0, min(1, (x * dx + y * dy) / size)) : 0
                let off = hypot(x - t * dx, y - t * dy)
                if off > far { (far, at) = (off, i) }
            }
            if let at {
                kept.insert(at)
                spans += [(from, at), (at, to)]
            }
        }
        return kept.sorted()
    }

    /// A stroke that comes back to where the drawing began makes an area.
    static func comesBack(_ screen: [CGPoint], near: Double = 24) -> Bool {
        guard screen.count >= 4, let first = screen.first, let last = screen.last else { return false }
        return hypot(last.x - first.x, last.y - first.y) <= near && screen.contains { hypot($0.x - first.x, $0.y - first.y) > near * 2 }
    }
}
