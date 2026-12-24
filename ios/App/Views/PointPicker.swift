import MapLibre
import SwiftUI

/// Move the map under the marker to choose a point.
struct PointPicker: View {
    var start: Coordinate?
    var use: (Coordinate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var center: Coordinate?

    var body: some View {
        NavigationStack {
            CenterMap(start: start, center: $center)
                .ignoresSafeArea(edges: .bottom)
                .overlay {
                    Image(systemName: "plus.viewfinder").font(.system(size: 44, weight: .medium)).foregroundStyle(.black)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .overlay(alignment: .bottomLeading) { MapCredit() }
                .navigationTitle("Choose a point")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Use point") {
                            if let center { use(center) }
                            dismiss()
                        }
                        .disabled(center == nil)
                    }
                }
        }
        .interactiveDismissDisabled()
    }
}

private struct CenterMap: UIViewRepresentable {
    var start: Coordinate?
    @Binding var center: Coordinate?

    func makeCoordinator() -> Coordinator { Coordinator($center) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = OfflineMap.makeMap()
        map.allowsRotating = false
        map.delegate = context.coordinator
        if let start {
            map.setCenter(CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude), zoomLevel: 15, animated: false)
        }
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {}

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var center: Binding<Coordinate?>
        init(_ center: Binding<Coordinate?>) { self.center = center }

        private func read(_ map: MLNMapView) {
            let point = map.centerCoordinate
            DispatchQueue.main.async {
                self.center.wrappedValue = Coordinate(latitude: point.latitude, longitude: point.longitude)
            }
        }
        func mapViewDidFinishLoadingMap(_ mapView: MLNMapView) { read(mapView) }
        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) { read(mapView) }
    }
}
