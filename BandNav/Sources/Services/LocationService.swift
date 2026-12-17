import Foundation
import CoreLocation
import Combine

@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var latestLocation: CLLocation?
    @Published private(set) var latestHeading: Double = 0
    @Published private(set) var isBackgroundTracking: Bool = false

    var onLocationUpdate: ((CLLocation) -> Void)?

    private let manager: CLLocationManager

    override init() {
        let mgr = CLLocationManager()
        self.manager = mgr
        self.authorizationStatus = mgr.authorizationStatus
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        mgr.distanceFilter = 4.0
        mgr.activityType = .automotiveNavigation
    }

    var latestCoordinate: Coordinate? {
        guard let loc = latestLocation else { return nil }
        return Coordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
    }

    var hasAlwaysPermission: Bool {
        authorizationStatus == .authorizedAlways
    }

    var hasAnyLocationPermission: Bool {
        authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse
    }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    func requestOneShotFix() {
        if hasAnyLocationPermission {
            manager.requestLocation()
        } else {
            requestPermission()
        }
    }

    /// Briefly enables active GPS updates (much faster than `requestLocation()`) to lock an origin coordinate quickly.
    func acquireQuickFix(timeoutSeconds: Double = 5.0) async -> Coordinate? {
        if let existing = latestLocation,
           abs(existing.timestamp.timeIntervalSinceNow) < 45,
           existing.horizontalAccuracy > 0 && existing.horizontalAccuracy <= 150 {
            return Coordinate(latitude: existing.coordinate.latitude, longitude: existing.coordinate.longitude)
        }
        guard hasAnyLocationPermission else {
            requestPermission()
            return nil
        }

        let wasTracking = isBackgroundTracking
        if !wasTracking {
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.startUpdatingLocation()
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let loc = latestLocation,
               abs(loc.timestamp.timeIntervalSinceNow) < 30,
               loc.horizontalAccuracy > 0 && loc.horizontalAccuracy <= 150 {
                if !wasTracking { manager.stopUpdatingLocation() }
                return Coordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        if !wasTracking {
            manager.stopUpdatingLocation()
        }
        return latestCoordinate
    }

    func startNavigationTracking() {
        guard hasAnyLocationPermission else {
            requestPermission()
            return
        }
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 4.0
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        isBackgroundTracking = true
    }

    func stopNavigationTracking() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        isBackgroundTracking = false
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if status == .authorizedWhenInUse {
                self.manager.requestAlwaysAuthorization()
                self.manager.requestLocation()
            } else if status == .authorizedAlways {
                self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.latestLocation = latest
            if latest.course >= 0 {
                self.latestHeading = latest.course
            }
            self.onLocationUpdate?(latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient CLError.locationUnknown while acquiring GPS lock
    }
}
