import MapLibre
import SwiftUI

struct OfflineMap: UIViewRepresentable {
    var reports: [Report]
    @Binding var selected: Report?
    var notes: [MapNote] = []
    var openNote: (MapNote) -> Void = { _ in }
    var openStack: ([Report]) -> Void = { _ in }
    var moved: (Coordinate) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = Self.makeMap()
        map.delegate = context.coordinator
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressed)))
        return map
    }

    static func makeMap() -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: try? MapPackage.style())
        map.setCenter(CLLocationCoordinate2D(latitude: 41.595, longitude: -93.63), zoomLevel: 11.5, animated: false)
        map.minimumZoomLevel = 8
        map.maximumZoomLevel = 18
        map.allowsTilting = false
        // The credit is always visible on the map screen, so the hidden-behind-a-button version isn't needed.
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.show(reports, on: map)
        context.coordinator.show(notes, on: map)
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

    final class Coordinator: NSObject, MLNMapViewDelegate {
        private var notePins: [Int64: NotePin] = [:]

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let center = mapView.centerCoordinate
            parent.moved(Coordinate(latitude: center.latitude, longitude: center.longitude))
        }

        /// Press and hold to add a note.
        @objc func pressed(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let map = press.view as? MLNMapView else { return }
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
            if let pin = annotation as? NotePin {
                let view = PinView(reuseIdentifier: nil)
                view.show(pin.note)
                return view
            }
            guard let pin = annotation as? Pin else { return nil }
            let view = PinView(reuseIdentifier: nil)
            view.show(pin.report, count: pin.count)
            return view
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            if let pin = annotation as? NotePin { return parent.openNote(pin.note) }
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

    final class PinView: MLNAnnotationView {
        /// Square and pale, so a note of yours never looks like a report.
        func show(_ note: MapNote) {
            frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            let badge = UIImageView(image: UIImage(systemName: "note.text",
                                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
            badge.frame = bounds.insetBy(dx: 8, dy: 8)
            badge.contentMode = .center
            badge.tintColor = .black
            badge.backgroundColor = UIColor(red: 1, green: 0.88, blue: 0.45, alpha: 1)
            badge.layer.cornerRadius = 5
            badge.layer.borderWidth = 1.5
            badge.layer.borderColor = UIColor.black.cgColor
            addSubview(badge)
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = "Your note: \(note.text)"
        }

        func show(_ report: Report, count: Int = 1) {
            frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            let badge = UIImageView(image: UIImage(systemName: report.category.symbol,
                                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
            badge.frame = bounds.insetBy(dx: 5, dy: 5)
            badge.contentMode = .center
            badge.tintColor = .white
            badge.backgroundColor = UIColor(report.category.color)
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
