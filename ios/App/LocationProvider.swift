import CoreLocation
import Observation

/// The phone's position, only while a report is being written.
@MainActor @Observable
final class LocationProvider: NSObject {
    /// What your own position must meet. Not adjustable: it goes out under your name.
    nonisolated static let maxAge: TimeInterval = 60
    nonisolated static let maxUncertainty = 100.0

    private(set) var last: CLLocation?
    private(set) var authorization = CLAuthorizationStatus.notDetermined
    private(set) var isApproximate = false
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var wanted = false

    /// The position, if it's recent and exact enough to put in a report.
    func fix(at now: Date = Date()) -> Coordinate? {
        guard let last, !isApproximate, now.timeIntervalSince(last.timestamp) <= Self.maxAge,
              last.horizontalAccuracy >= 0, last.horizontalAccuracy <= Self.maxUncertainty else { return nil }
        return Coordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
    }

    /// What to tell the person when there's no usable fix.
    var problem: String {
        if authorization == .denied || authorization == .restricted {
            return "Location access is off for this app. Pick a point on the map, send without one, or turn it on in Settings."
        }
        if isApproximate {
            return "Precise Location is off for this app. Pick a point on the map, send without one, or turn it on in Settings."
        }
        if let last, last.horizontalAccuracy > Self.maxUncertainty {
            return "Your position is only approximate, within \(Int(last.horizontalAccuracy)) m. Waiting for a better one."
        }
        return "Finding your position…"
    }

    func start() {
        wanted = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    /// True when a good fix is about to get too old. A missing or rough one is left to improve:
    /// restarting updates would only set it back.
    nonisolated static func isAgeing(seconds: TimeInterval, uncertainty: Double) -> Bool {
        seconds > maxAge - 20 && uncertainty >= 0 && uncertainty <= maxUncertainty
    }

    /// A phone that isn't moving may stop sending updates, so ask again before the last one gets old.
    func refreshIfAgeing(at now: Date = Date()) {
        guard wanted, let last, Self.isAgeing(seconds: now.timeIntervalSince(last.timestamp),
                                              uncertainty: last.horizontalAccuracy) else { return }
        manager.stopUpdatingLocation()
        manager.startUpdatingLocation()
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
    }
}

extension LocationProvider: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            authorization = manager.authorizationStatus
            isApproximate = manager.accuracyAuthorization == .reducedAccuracy
            if wanted { manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { last = locations.last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
