import MapLibre
import SwiftUI

/// Somewhere to move the map to, once.
struct MapFocus: Equatable {
    var id = UUID()
    var place: Coordinate
    var zoom = 15.0
}

struct OfflineMap: UIViewRepresentable {
    var reports: [Report]
    @Binding var selected: Report?
    var notes: [MapNote] = []
    var openNote: (MapNote) -> Void = { _ in }
    var openStack: ([Report]) -> Void = { _ in }
    var moved: (Coordinate, Double) -> Void = { _, _ in }
    var lines: [MapLine] = []
    /// Other people's, drawn in another color.
    var layers: [HeldLayer] = []
    var openLayer: (HeldLayer.ID) -> Void = { _ in }
    /// While not nil, taps add to the path and don't open pins.
    var measuring: Drawing?
    var shape = Drawing.Shape.points
    /// Called with nil when a drag is given up.
    var preview: (Drawing?) -> Void = { _ in }
    var measured: (Drawing) -> Void = { _ in }
    var places: [UsefulPlace] = []
    var openPlace: (UsefulPlace) -> Void = { _ in }
    var antennas: [Antenna] = []
    var myAntenna: UInt32?
    var ringed: Antenna?
    /// Called with none when the tap wasn't on one.
    var openAntennas: ([Antenna]) -> Void = { _ in }
    /// Listed by a public node map, drawn apart from radios on this mesh.
    var known: [KnownAntenna] = []
    var openKnown: ([KnownAntenna]) -> Void = { _ in }
    var focus: MapFocus?
    var coverage: [CoverageCell] = []
    /// Added maps. The map is drawn again when they change.
    var maps: [AddedMap] = []
    var alerts: [AlertOutline] = []

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = Self.makeMap()
        map.delegate = context.coordinator
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressed)))
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        for other in map.gestureRecognizers ?? [] where (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 {
            tap.require(toFail: other)
        }
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        let drag = context.coordinator.drag
        drag.maximumNumberOfTouches = 1
        drag.isEnabled = false
        drag.delegate = context.coordinator
        map.addGestureRecognizer(drag)
        return map
    }

    static func makeMap() -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: try? MapPackage.style())
        let start = MapLibrary.start()
        map.setCenter(CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude), zoomLevel: 11.5, animated: false)
        map.minimumZoomLevel = 1
        map.maximumZoomLevel = 18
        map.allowsTilting = false
        // The credit is always visible on the map screen, so the hidden-behind-a-button version isn't needed.
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.use(maps, on: map)
        context.coordinator.show(reports, on: map)
        context.coordinator.show(notes, on: map)
        context.coordinator.show(layers, on: map)
        context.coordinator.draw(lines, measuring, on: map)
        context.coordinator.dragToDraw(on: map)
        context.coordinator.show(known, on: map)
        context.coordinator.show(antennas, ringed: ringed, on: map)
        context.coordinator.show(places, on: map)
        context.coordinator.show(coverage, on: map)
        context.coordinator.show(alerts, on: map)
        context.coordinator.move(to: focus, on: map)
    }

    final class Pin: MLNPointAnnotation {
        var report: Report
        /// How many reports sit on this exact spot.
        var count: Int
        init(_ report: Report, _ place: Coordinate, count: Int) {
            self.report = report
            self.count = count
            super.init()
            coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    final class NotePin: MLNPointAnnotation {
        var note: MapNote
        init(_ note: MapNote) {
            self.note = note
            super.init()
            coordinate = CLLocationCoordinate2D(latitude: note.place.latitude, longitude: note.place.longitude)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    final class SharedNotePin: MLNPointAnnotation {
        var layer = HeldLayer.ID(publicKey: Data(), layer: "")
        var text = ""
    }
    final class SharedLine: MLNPolyline {}
    final class SharedArea: MLNPolygon {}

    /// The path being measured, drawn in another color than saved lines.
    final class Measure: MLNPolyline {}
    final class Dot: MLNPointAnnotation {}

    final class Coordinator: NSObject, MLNMapViewDelegate, UIGestureRecognizerDelegate {
        private var drawn: [MLNAnnotation] = []
        private var drawnLines: [MLNAnnotation] = []
        private var shown: ([MapLine], Drawing?) = ([], nil)

        func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MLNMapView else { return }
            guard let points = parent.measuring else { return openPlace(at: tap.location(in: map), on: map) }
            var drawing = points
            drawing.tap(place(tap.location(in: map), on: map), shape: parent.shape)
            parent.measured(drawing)
        }

        private func place(_ point: CGPoint, on map: MLNMapView) -> Coordinate {
            let place = map.convert(point, toCoordinateFrom: map)
            return Coordinate(latitude: place.latitude, longitude: place.longitude)
        }

        private(set) lazy var drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        private var stroke: [CGPoint] = []
        /// Where the finger landed. The drag is only noticed once it has moved a little.
        private var touched: CGPoint?

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gesture === drag, base == nil { touched = touch.location(in: gesture.view) }
            return true
        }

        /// What was drawn before this drag.
        private var base: Drawing?

        /// While a shape is drawn by dragging, one finger draws and two move the map.
        func dragToDraw(on map: MLNMapView) {
            // A drag in progress finishes first.
            guard base == nil else { return }
            let draws = parent.shape != .points && parent.measuring.map { !$0.isArea && !$0.isFull } == true
            guard drag.isEnabled != draws else { return }
            drag.isEnabled = draws
            for case let pan as UIPanGestureRecognizer in map.gestureRecognizers ?? [] where pan !== drag {
                if draws, pan.maximumNumberOfTouches == 1 {
                    pan.maximumNumberOfTouches = 2
                    pan.minimumNumberOfTouches = 2
                    movers.append(pan)
                }
            }
            if !draws {
                movers.forEach { $0.minimumNumberOfTouches = 1; $0.maximumNumberOfTouches = 1 }
                movers = []
            }
        }
        private var movers: [UIPanGestureRecognizer] = []

        @objc private func dragged(_ drag: UIPanGestureRecognizer) {
            guard let map = drag.view as? MLNMapView else { return }
            let at = drag.location(in: map)
            switch drag.state {
            case .began:
                base = parent.measuring
                stroke = [touched ?? at, at]
                parent.preview(result(on: map))
            case .changed:
                guard let last = stroke.last, hypot(at.x - last.x, at.y - last.y) >= 4 else { return }
                if parent.shape == .circle { stroke = [stroke[0], at] } else { stroke.append(at) }
                parent.preview(result(on: map))
            case .ended:
                var done = result(on: map)
                if parent.shape == .freehand, let points = done?.points,
                   Drawing.comesBack(points.map { map.convert(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude), toPointTo: map) }) {
                    done?.closeStroke()
                }
                finish()
                if let done { parent.measured(done) }
            default: finish()
            }
        }

        private func finish() {
            (base, stroke) = (nil, [])
            parent.preview(nil)
        }

        private func result(on map: MLNMapView) -> Drawing? {
            guard var drawing = base, let first = stroke.first, let last = stroke.last else { return nil }
            if parent.shape == .circle { return .circle(center: place(first, on: map), edge: place(last, on: map)) }
            let kept = Drawing.simplify(stroke, room: Drawing.most - drawing.points.count)
            drawing.add(kept.map { place(stroke[$0], on: map) })
            return drawing
        }

        // Useful places are drawn into the map itself, under every pin, so they can never cover a report.
        private static let placeLayer = "useful-places"
        private var shownPlaces: [UsefulPlace] = []
        private var movedTo: UUID?

        private var maps: [AddedMap]?
        func use(_ maps: [AddedMap], on map: MLNMapView) {
            defer { self.maps = maps }
            guard let before = self.maps, before != maps, let style = try? MapPackage.style() else { return }
            map.styleURL = style
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            shownPlaces = []
            (shownAntennas, shownRing) = ([], nil)
            shownKnown = []
            shownCoverage = []
            shownAlerts = []
            show(parent.known, on: mapView)
            show(parent.antennas, ringed: parent.ringed, on: mapView)
            show(parent.places, on: mapView)
            show(parent.coverage, on: mapView)
            show(parent.alerts, on: mapView)
        }

        func show(_ places: [UsefulPlace], on map: MLNMapView) {
            guard places != shownPlaces, let style = map.style else { return }
            shownPlaces = places
            let shape = MLNShapeCollectionFeature(shapes: places.enumerated().map { i, place in
                let feature = MLNPointFeature()
                feature.coordinate = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)
                feature.attributes = ["index": i, "icon": Self.icon(place.kind), "name": place.name ?? ""]
                return feature
            })
            // The map's own hospital and fire station names would double up.
            for layer in style.layers where layer.identifier == "poi" || layer.identifier.hasPrefix("poi-") { layer.isVisible = places.isEmpty }
            if let source = style.source(withIdentifier: Self.placeLayer) as? MLNShapeSource {
                source.shape = shape
                return
            }
            for kind in UsefulPlace.Kind.allCases { style.setImage(Self.image(kind), forName: Self.icon(kind)) }
            let source = MLNShapeSource(identifier: Self.placeLayer, shape: shape)
            style.addSource(source)
            let icons = MLNSymbolStyleLayer(identifier: Self.placeLayer, source: source)
            icons.iconImageName = NSExpression(forKeyPath: "icon")
            icons.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(icons)
            let names = MLNSymbolStyleLayer(identifier: Self.placeLayer + "-names", source: source)
            names.text = NSExpression(forKeyPath: "name")
            names.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
            names.textFontSize = NSExpression(forConstantValue: 12)
            names.textAnchor = NSExpression(forConstantValue: "top")
            names.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.1)))
            names.textColor = NSExpression(forConstantValue: Self.placeColor)
            names.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            names.textHaloWidth = NSExpression(forConstantValue: 1.5)
            names.minimumZoomLevel = 13
            style.addLayer(names)
        }

        private static let antennaLayer = "antennas"
        private var shownAntennas: [Antenna] = []
        private var shownRing: Antenna?

        /// Drawn into the map itself, under every pin, like useful places.
        func show(_ antennas: [Antenna], ringed: Antenna?, on map: MLNMapView) {
            guard antennas != shownAntennas || ringed != shownRing, let style = map.style else { return }
            (shownAntennas, shownRing) = (antennas, ringed)
            // Radios that share only roughly where they are often land on exactly the same spot.
            let now = Date()
            let spots = Dictionary(grouping: antennas, by: \.coordinate).values.map { here in
                let first = here[0], feature = MLNPointFeature()
                feature.coordinate = CLLocationCoordinate2D(latitude: first.coordinate.latitude, longitude: first.coordinate.longitude)
                feature.attributes = ["icon": Self.antennaIcon(exact: here.contains(where: \.isExact), mine: here.contains { $0.id == parent.myAntenna }),
                                      "name": here.count > 1 ? "\(here.count) radios" : first.short,
                                      "opacity": here.allSatisfy { $0.isOld(at: now) } ? 0.55 : 1]
                return feature
            }
            let area = ringed.flatMap { antenna -> MLNPolygonFeature? in
                guard !antenna.isExact, let meters = antenna.position.uncertainty else { return nil }
                let middle = antenna.coordinate
                let edge = Coordinate(latitude: middle.latitude + meters / 111_320, longitude: middle.longitude)
                let points = Drawing.circle(center: middle, edge: edge).points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                return MLNPolygonFeature(coordinates: points, count: UInt(points.count))
            }
            let points = MLNShapeCollectionFeature(shapes: spots), ring = MLNShapeCollectionFeature(shapes: area.map { [$0] } ?? [])
            if let source = style.source(withIdentifier: Self.antennaLayer) as? MLNShapeSource,
               let ringSource = style.source(withIdentifier: Self.antennaLayer + "-area") as? MLNShapeSource {
                source.shape = points
                ringSource.shape = ring
                return
            }
            for exact in [true, false] {
                for mine in [true, false] { style.setImage(Self.antennaImage(exact: exact, mine: mine), forName: Self.antennaIcon(exact: exact, mine: mine)) }
            }
            let ringSource = MLNShapeSource(identifier: Self.antennaLayer + "-area", shape: ring)
            style.addSource(ringSource)
            let fill = MLNFillStyleLayer(identifier: Self.antennaLayer + "-area", source: ringSource)
            fill.fillColor = NSExpression(forConstantValue: Self.antennaColor)
            fill.fillOpacity = NSExpression(forConstantValue: 0.1)
            style.addLayer(fill)
            let edge = MLNLineStyleLayer(identifier: Self.antennaLayer + "-edge", source: ringSource)
            edge.lineColor = NSExpression(forConstantValue: Self.antennaColor)
            edge.lineWidth = NSExpression(forConstantValue: 2)
            edge.lineDashPattern = NSExpression(forConstantValue: [3, 2])
            style.addLayer(edge)
            let source = MLNShapeSource(identifier: Self.antennaLayer, shape: points)
            style.addSource(source)
            let icons = MLNSymbolStyleLayer(identifier: Self.antennaLayer, source: source)
            icons.iconImageName = NSExpression(forKeyPath: "icon")
            icons.iconAllowsOverlap = NSExpression(forConstantValue: true)
            icons.iconOpacity = NSExpression(forKeyPath: "opacity")
            style.addLayer(icons)
            let names = MLNSymbolStyleLayer(identifier: Self.antennaLayer + "-names", source: source)
            names.text = NSExpression(forKeyPath: "name")
            names.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
            names.textFontSize = NSExpression(forConstantValue: 12)
            names.textAnchor = NSExpression(forConstantValue: "top")
            names.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.3)))
            names.textColor = NSExpression(forConstantValue: Self.antennaColor)
            names.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            names.textHaloWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(names)
        }

        private static let antennaColor = UIColor(red: 0.04, green: 0.36, blue: 0.40, alpha: 1)
        private static func antennaIcon(exact: Bool, mine: Bool) -> String { "antenna" + (exact ? "" : "-vague") + (mine ? "-mine" : "") }

        /// Solid when the location is exact, dashed when it isn't or the radio doesn't say. Yours has a gold ring.
        private static func antennaImage(exact: Bool, mine: Bool) -> UIImage {
            let size = CGSize(width: 34, height: 34)
            return UIGraphicsImageRenderer(size: size).image { _ in
                if mine {
                    UIColor(red: 0.95, green: 0.71, blue: 0.20, alpha: 1).setFill()
                    UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 34, height: 34)).fill()
                }
                let circle = UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: 26, height: 26))
                (exact ? antennaColor : .white).setFill()
                circle.fill()
                (exact ? UIColor.white : antennaColor).setStroke()
                circle.lineWidth = 2
                if !exact { circle.setLineDash([4, 2.8], count: 2, phase: 0) }
                circle.stroke()
                let symbol = UIImage(systemName: "antenna.radiowaves.left.and.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))?
                    .withTintColor(exact ? .white : antennaColor, renderingMode: .alwaysOriginal)
                if let symbol {
                    let scale = min(1, 17 / max(symbol.size.width, symbol.size.height))
                    let fit = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                    symbol.draw(in: CGRect(x: 17 - fit.width / 2, y: 17 - fit.height / 2, width: fit.width, height: fit.height))
                }
            }
        }

        /// The radios under a finger, or none.
        private func antennas(at point: CGPoint, on map: MLNMapView) -> (found: [Antenna], distance: CGFloat) {
            let near = shownAntennas.map { antenna -> (antenna: Antenna, distance: CGFloat) in
                let spot = map.convert(CLLocationCoordinate2D(latitude: antenna.coordinate.latitude, longitude: antenna.coordinate.longitude), toPointTo: map)
                return (antenna, hypot(spot.x - point.x, spot.y - point.y))
            }.filter { $0.distance <= 22 }
            return (near.map(\.antenna), near.map(\.distance).min() ?? .infinity)
        }

        private static let coverageLayer = "coverage"
        private var shownCoverage: [CoverageCell] = []

        /// Colored squares, under the roads and everything else.
        func show(_ cells: [CoverageCell], on map: MLNMapView) {
            guard cells != shownCoverage, let style = map.style else { return }
            shownCoverage = cells
            for strength in CoverageCell.Strength.allCases {
                let name = Self.coverageLayer + "-" + strength.rawValue
                let shape = MLNShapeCollectionFeature(shapes: cells.filter { $0.strength == strength }.map { cell in
                    let corners = cell.corners.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    return MLNPolygonFeature(coordinates: corners, count: UInt(corners.count))
                })
                if let source = style.source(withIdentifier: name) as? MLNShapeSource {
                    source.shape = shape
                    continue
                }
                let source = MLNShapeSource(identifier: name, shape: shape)
                style.addSource(source)
                let layer = MLNFillStyleLayer(identifier: name, source: source)
                layer.fillColor = NSExpression(forConstantValue: strength.color)
                layer.fillOpacity = NSExpression(forConstantValue: 0.45)
                layer.fillAntialiased = NSExpression(forConstantValue: false)
                if let roads = style.layer(withIdentifier: "road-edge") { style.insertLayer(layer, below: roads) } else { style.addLayer(layer) }
            }
        }

        private var shownAlerts: [AlertOutline] = []

        /// Borders of counties with a weather alert.
        func show(_ alerts: [AlertOutline], on map: MLNMapView) {
            guard alerts != shownAlerts, let style = map.style else { return }
            shownAlerts = alerts
            for isWarning in [false, true] {
                let name = isWarning ? "weather-warning" : "weather-watch"
                let shape = MLNShapeCollectionFeature(shapes: alerts.filter { $0.isWarning == isWarning }.flatMap { outline in
                    (County.all[outline.county]?.rings ?? []).map { ring in
                        let points = ring.filter { $0.count == 2 }.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
                        return MLNPolylineFeature(coordinates: points, count: UInt(points.count))
                    }
                })
                if let source = style.source(withIdentifier: name) as? MLNShapeSource {
                    source.shape = shape
                    continue
                }
                let source = MLNShapeSource(identifier: name, shape: shape)
                style.addSource(source)
                let layer = MLNLineStyleLayer(identifier: name, source: source)
                layer.lineColor = NSExpression(forConstantValue: isWarning ? UIColor(red: 0.75, green: 0.15, blue: 0.18, alpha: 1) : UIColor(red: 0.70, green: 0.42, blue: 0, alpha: 1))
                layer.lineWidth = NSExpression(forConstantValue: 4)
                layer.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(layer)
            }
        }

        func move(to focus: MapFocus?, on map: MLNMapView) {
            guard let focus, focus.id != movedTo else { return }
            movedTo = focus.id
            map.setCenter(CLLocationCoordinate2D(latitude: focus.place.latitude, longitude: focus.place.longitude),
                          zoomLevel: focus.zoom < 15 ? focus.zoom : max(map.zoomLevel, focus.zoom), animated: true)
        }

        private func openPlace(at point: CGPoint, on map: MLNMapView) {
            // A report or note under the finger wins.
            let covered = (Array(pins.values) as [MLNPointAnnotation] + Array(notePins.values) + sharedNotes).contains {
                let spot = map.convert($0.coordinate, toPointTo: map)
                return abs(spot.x - point.x) <= 22 && abs(spot.y - point.y) <= 22
            }
            guard !covered else { return }
            let near = map.visibleFeatures(in: CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36),
                                           styleLayerIdentifiers: [Self.placeLayer])
            let closest = near.compactMap { feature -> (UsefulPlace, CGFloat)? in
                guard let i = (feature.attribute(forKey: "index") as? NSNumber)?.intValue, shownPlaces.indices.contains(i) else { return nil }
                let spot = map.convert(feature.coordinate, toPointTo: map)
                return (shownPlaces[i], hypot(spot.x - point.x, spot.y - point.y))
            }.min { $0.1 < $1.1 }
            let antennas = antennas(at: point, on: map)
            if let closest, closest.1 < antennas.distance { return parent.openPlace(closest.0) }
            parent.openAntennas(antennas.found)
            if antennas.found.isEmpty { openKnown(at: point, on: map) }
        }

        private static let knownLayer = "known-antennas"
        private static let knownColor = UIColor(red: 0.42, green: 0.35, blue: 0.55, alpha: 1)
        private var shownKnown: [KnownAntenna] = []

        /// Rings, gathered into one numbered dot where they crowd. Under everything a person or this mesh put on the map.
        func show(_ known: [KnownAntenna], on map: MLNMapView) {
            guard known != shownKnown, let style = map.style else { return }
            shownKnown = known
            let shape = MLNShapeCollectionFeature(shapes: known.enumerated().map { i, antenna in
                let feature = MLNPointFeature()
                feature.coordinate = CLLocationCoordinate2D(latitude: antenna.lat, longitude: antenna.lon)
                feature.attributes = ["index": i, "name": antenna.short ?? "", "edge": antenna.relay == true ? 4 : 2.5]
                return feature
            })
            if let source = style.source(withIdentifier: Self.knownLayer) as? MLNShapeSource {
                source.shape = shape
                return
            }
            let source = MLNShapeSource(identifier: Self.knownLayer, shape: shape,
                                        options: [.clustered: true, .clusterRadius: 34, .maximumZoomLevelForClustering: 12])
            style.addSource(source)
            let one = MLNCircleStyleLayer(identifier: Self.knownLayer, source: source)
            one.predicate = NSPredicate(format: "cluster != YES")
            one.circleColor = NSExpression(forConstantValue: UIColor.white)
            one.circleRadius = NSExpression(forConstantValue: 7)
            one.circleStrokeColor = NSExpression(forConstantValue: Self.knownColor)
            one.circleStrokeWidth = NSExpression(forKeyPath: "edge")
            let many = MLNCircleStyleLayer(identifier: Self.knownLayer + "-many", source: source)
            many.predicate = NSPredicate(format: "cluster == YES")
            many.circleColor = NSExpression(forConstantValue: Self.knownColor)
            many.circleRadius = NSExpression(forConstantValue: 15)
            many.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            many.circleStrokeWidth = NSExpression(forConstantValue: 2)
            let count = MLNSymbolStyleLayer(identifier: Self.knownLayer + "-count", source: source)
            count.predicate = NSPredicate(format: "cluster == YES")
            count.text = NSExpression(format: "CAST(point_count, 'NSString')")
            count.textColor = NSExpression(forConstantValue: UIColor.white)
            count.textAllowsOverlap = NSExpression(forConstantValue: true)
            let names = MLNSymbolStyleLayer(identifier: Self.knownLayer + "-names", source: source)
            names.predicate = NSPredicate(format: "cluster != YES")
            names.text = NSExpression(forKeyPath: "name")
            names.textAnchor = NSExpression(forConstantValue: "top")
            names.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 0.9)))
            names.textColor = NSExpression(forConstantValue: Self.knownColor)
            names.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            names.textHaloWidth = NSExpression(forConstantValue: 1.5)
            names.minimumZoomLevel = 11
            for text in [count, names] {
                text.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
                text.textFontSize = NSExpression(forConstantValue: 12)
            }
            for layer in [one, many, count, names] as [MLNStyleLayer] { style.addLayer(layer) }
        }

        private func openKnown(at point: CGPoint, on map: MLNMapView) {
            let found = map.visibleFeatures(in: CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36),
                                            styleLayerIdentifiers: [Self.knownLayer, Self.knownLayer + "-many"])
            if let group = found.compactMap({ $0 as? MLNPointFeatureCluster }).first, let source = map.style?.source(withIdentifier: Self.knownLayer) as? MLNShapeSource {
                let zoom = source.zoomLevel(forExpanding: group)
                return map.setCenter(group.coordinate, zoomLevel: zoom > 0 ? zoom : map.zoomLevel + 2, animated: true)
            }
            let indexes = Set(found.compactMap { ($0.attribute(forKey: "index") as? NSNumber)?.intValue })
            let known = indexes.sorted().filter(shownKnown.indices.contains).map { shownKnown[$0] }
            if !known.isEmpty { parent.openKnown(known) }
        }

        private static let placeColor = UIColor(red: 0.10, green: 0.30, blue: 0.45, alpha: 1)
        private static func icon(_ kind: UsefulPlace.Kind) -> String { "useful-" + kind.rawValue }

        /// White and square, unlike a report's round colored pin.
        private static func image(_ kind: UsefulPlace.Kind) -> UIImage {
            let size = CGSize(width: 24, height: 24)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let box = UIBezierPath(roundedRect: CGRect(x: 1, y: 1, width: 22, height: 22), cornerRadius: 5)
                UIColor.white.setFill()
                box.fill()
                placeColor.setStroke()
                box.lineWidth = 1.5
                box.stroke()
                let symbol = UIImage(systemName: kind.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))?
                    .withTintColor(placeColor, renderingMode: .alwaysOriginal)
                if let symbol {
                    let scale = min(1, 16 / max(symbol.size.width, symbol.size.height))
                    let fit = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                    symbol.draw(in: CGRect(x: 12 - fit.width / 2, y: 12 - fit.height / 2, width: fit.width, height: fit.height))
                }
            }
        }

        func draw(_ lines: [MapLine], _ measuring: Drawing?, on map: MLNMapView) {
            let sameLines = shown.0 == lines
            guard !sameLines || shown.1 != measuring else { return }
            shown = (lines, measuring)
            map.removeAnnotations(drawn)
            func path(_ points: [Coordinate]) -> [CLLocationCoordinate2D] {
                points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            }
            // Shading goes first, under the outlines.
            func shade(_ points: [Coordinate]) -> MLNPolygon { MLNPolygon(coordinates: path(points), count: UInt(points.count)) }
            if !sameLines { // a drag redraws many times, and these don't change
                map.removeAnnotations(drawnLines)
                drawnLines = lines.filter(\.isArea).map { shade($0.points) }
                drawnLines += lines.filter { $0.points.count > 1 }.map {
                    let points = path($0.points)
                    return MLNPolyline(coordinates: points, count: UInt(points.count))
                }
                map.addAnnotations(drawnLines)
            }
            drawn = []
            guard let measuring else { return }
            if measuring.isArea { drawn.append(shade(measuring.points)) }
            let points = path(measuring.points)
            if points.count > 1 { drawn.append(Measure(coordinates: points, count: UInt(points.count))) }
            drawn += path(measuring.dots).map {
                let dot = Dot()
                dot.coordinate = $0
                return dot
            }
            map.addAnnotations(drawn)
        }

        private var shownLayers: [HeldLayer] = []
        private var drawnLayers: [MLNAnnotation] = []
        private var sharedNotes: [SharedNotePin] { drawnLayers.compactMap { $0 as? SharedNotePin } }

        func show(_ layers: [HeldLayer], on map: MLNMapView) {
            guard layers != shownLayers else { return }
            shownLayers = layers
            map.removeAnnotations(drawnLayers)
            var areas: [MLNAnnotation] = [], paths: [MLNAnnotation] = [], pins: [MLNAnnotation] = []
            for held in layers {
                for item in held.layer.items {
                    let points = item.coordinates.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    if item.isNote {
                        let pin = SharedNotePin()
                        (pin.coordinate, pin.layer, pin.text) = (points[0], held.id, item.title)
                        pins.append(pin)
                    } else {
                        if item.isArea { areas.append(SharedArea(coordinates: points, count: UInt(points.count))) }
                        paths.append(SharedLine(coordinates: points, count: UInt(points.count)))
                    }
                }
            }
            drawnLayers = areas + paths + pins
            map.addAnnotations(drawnLayers)
        }

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            annotation is SharedLine ? OfflineMap.sharedColor : annotation is Measure ? .black : UIColor(red: 0.55, green: 0.36, blue: 0.0, alpha: 1)
        }

        func mapView(_ mapView: MLNMapView, fillColorForPolygonAnnotation annotation: MLNPolygon) -> UIColor {
            annotation is SharedArea ? OfflineMap.sharedColor : UIColor(red: 0.55, green: 0.36, blue: 0.0, alpha: 1)
        }

        func mapView(_ mapView: MLNMapView, alphaForShapeAnnotation annotation: MLNShape) -> CGFloat { annotation is MLNPolygon ? 0.18 : 1 }

        /// Taps go through to the pins.
        func mapView(_ mapView: MLNMapView, shapeAnnotationIsEnabled annotation: MLNShape) -> Bool { false }

        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat { 4 }

        private var notePins: [Int64: NotePin] = [:]

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let center = mapView.centerCoordinate
            parent.moved(Coordinate(latitude: center.latitude, longitude: center.longitude), mapView.zoomLevel)
        }

        /// Press and hold to add a note.
        @objc func pressed(_ press: UILongPressGestureRecognizer) {
            guard parent.measuring == nil, press.state == .began, let map = press.view as? MLNMapView else { return }
            let point = map.convert(press.location(in: map), toCoordinateFrom: map)
            parent.openNote(MapNote(place: Coordinate(latitude: point.latitude, longitude: point.longitude), text: ""))
        }

        func show(_ notes: [MapNote], on map: MLNMapView) {
            let current = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
            let gone = notePins.filter { current[$0.key] != $0.value.note }
            map.removeAnnotations(Array(gone.values))
            gone.keys.forEach { notePins[$0] = nil }
            for note in notes where notePins[note.id] == nil {
                let pin = NotePin(note)
                notePins[note.id] = pin
                map.addAnnotation(pin)
            }
        }

        var parent: OfflineMap
        private var pins: [Int64: Pin] = [:]
        private var focused: Int64?

        init(_ parent: OfflineMap) { self.parent = parent }

        func show(_ reports: [Report], on map: MLNMapView) {
            let current = Dictionary(uniqueKeysWithValues: reports.map { ($0.id, $0) })
            let counts = Dictionary(grouping: reports.compactMap(\.coordinate), by: { $0 }).mapValues(\.count)
            let gone = pins.filter {
                current[$0.key] != $0.value.report || $0.value.count != $0.value.report.coordinate.flatMap { counts[$0] }
            }
            map.removeAnnotations(Array(gone.values))
            gone.keys.forEach { pins[$0] = nil }
            for report in reports.sorted(by: { $0.category != .sos && $1.category == .sos }) where pins[report.id] == nil {
                guard let place = report.coordinate else { continue }
                let pin = Pin(report, place, count: counts[place] ?? 1)
                pins[report.id] = pin
                map.addAnnotation(pin)
            }
            if parent.selected?.id != focused {
                focused = parent.selected?.id
                if let focused, let pin = pins[focused] {
                    map.setCenter(pin.coordinate, zoomLevel: max(map.zoomLevel, 14), animated: true)
                }
            }
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            if annotation is Dot {
                let view = MLNAnnotationView(reuseIdentifier: nil)
                view.frame = CGRect(x: 0, y: 0, width: 12, height: 12)
                view.backgroundColor = .black
                view.layer.cornerRadius = 6
                view.layer.borderWidth = 2
                view.layer.borderColor = UIColor.white.cgColor
                return view
            }
            if let pin = annotation as? NotePin {
                let view = PinView(reuseIdentifier: nil)
                view.show(pin.note)
                return view
            }
            if let pin = annotation as? SharedNotePin {
                let view = PinView(reuseIdentifier: nil)
                view.show(shared: pin.text)
                return view
            }
            guard let pin = annotation as? Pin else { return nil }
            let view = PinView(reuseIdentifier: nil)
            view.show(pin.report, count: pin.count)
            return view
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            guard parent.measuring == nil else { return }
            if let pin = annotation as? NotePin { return parent.openNote(pin.note) }
            if let pin = annotation as? SharedNotePin { return parent.openLayer(pin.layer) }
            guard let pin = annotation as? Pin else { return }
            // Anything under the same fingertip goes in one list, distress first, then newest.
            let spot = mapView.convert(pin.coordinate, toPointTo: mapView)
            let near = pins.values.filter {
                let other = mapView.convert($0.coordinate, toPointTo: mapView)
                return hypot(other.x - spot.x, other.y - spot.y) < 24
            }.map(\.report)
            if near.count > 1 {
                return parent.openStack(near.sorted {
                    if ($0.category == .sos) != ($1.category == .sos) { return $0.category == .sos }
                    return $0.observedAt > $1.observedAt
                })
            }
            focused = pin.report.id // it's already on screen, so don't move the map
            parent.selected = pin.report
        }
    }

    /// Other people's drawings.
    static let sharedColor = UIColor(red: 0.64, green: 0.10, blue: 0.36, alpha: 1)

    final class PinView: MLNAnnotationView {
        /// Square and pale, so a note of yours never looks like a report.
        func show(_ note: MapNote) {
            noteBadge(ink: .black, paper: UIColor(red: 1, green: 0.88, blue: 0.45, alpha: 1))
            accessibilityLabel = "Your note: \(note.text)"
        }

        func show(shared text: String) {
            noteBadge(ink: OfflineMap.sharedColor, paper: UIColor(red: 1, green: 0.90, blue: 0.95, alpha: 1))
            accessibilityLabel = "Shared note: \(text)"
        }

        private func noteBadge(ink: UIColor, paper: UIColor) {
            frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            let badge = UIImageView(image: UIImage(systemName: "note.text",
                                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
            badge.frame = bounds.insetBy(dx: 8, dy: 8)
            badge.contentMode = .center
            badge.tintColor = ink
            badge.backgroundColor = paper
            badge.layer.cornerRadius = 5
            badge.layer.borderWidth = 1.5
            badge.layer.borderColor = ink.cgColor
            addSubview(badge)
            isAccessibilityElement = true
            accessibilityTraits = .button
        }

        func show(_ report: Report, count: Int = 1) {
            frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            let badge = UIImageView(image: UIImage(systemName: report.symbol,
                                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
            badge.frame = bounds.insetBy(dx: 5, dy: 5)
            badge.contentMode = .center
            badge.tintColor = .white
            badge.backgroundColor = UIColor(report.color)
            badge.layer.cornerRadius = badge.bounds.width / 2
            badge.layer.borderWidth = 2.5
            badge.layer.borderColor = UIColor.white.cgColor
            addSubview(badge)
            if report.verdict == .verified {
                let seal = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
                seal.frame = CGRect(x: 27, y: 2, width: 16, height: 16)
                seal.tintColor = UIColor(red: 0.12, green: 0.55, blue: 0.24, alpha: 1)
                seal.backgroundColor = .white
                seal.layer.cornerRadius = 8
                addSubview(seal)
            }
            if count > 1 {
                let number = UILabel(frame: CGRect(x: 26, y: 26, width: 18, height: 18))
                number.text = count > 9 ? "9+" : "\(count)"
                number.font = .systemFont(ofSize: 11, weight: .bold)
                number.textAlignment = .center
                number.textColor = .white
                number.backgroundColor = .black
                number.layer.cornerRadius = 9
                number.layer.masksToBounds = true
                addSubview(number)
            }
            layer.shadowOpacity = 0.3
            layer.shadowRadius = 2
            layer.shadowOffset = CGSize(width: 0, height: 1)
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = "\(report.title), \(report.status). \(report.details)"
                + (count > 1 ? " One of \(count) reports here." : "")
        }
    }
}

extension Report {
    var color: Color { custom?.tint ?? category.color }
}

extension CustomCategory {
    var tint: Color { Self.tint(color) }

    static func tint(_ name: String) -> Color {
        let hex = colors.first { $0.name == name }?.hex ?? colors[0].hex
        return Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Category {
    var color: Color {
        switch self {
        case .fire: Color(red: 0.80, green: 0.27, blue: 0.13)
        case .sos: Color(red: 0.72, green: 0.05, blue: 0.12)
        case .road, .hazard: Color(red: 0.70, green: 0.42, blue: 0.03)
        case .power, .weather: Color(red: 0.42, green: 0.32, blue: 0.62)
        case .flood, .water: Color(red: 0.11, green: 0.42, blue: 0.62)
        case .medical: Color(red: 0.70, green: 0.17, blue: 0.36)
        case .shelter, .supplies: Color(red: 0.18, green: 0.45, blue: 0.31)
        case .comms, .info, .other: Color(red: 0.33, green: 0.36, blue: 0.40)
        }
    }
}
