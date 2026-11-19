import Foundation
import Combine
import CoreLocation

final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var userLocation: CLLocation? = nil
    @Published var heading: CLHeading? = nil
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    var isNavigating: Bool = false {
        didSet { updateAccuracy() }
    }

    var shouldShowSettingsPrompt: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 3
        authorizationStatus = manager.authorizationStatus
    }

    func requestLocationPermission() {
        manager.requestWhenInUseAuthorization()
    }

    func startUpdatingLocation() {
        updateAccuracy()
        manager.activityType = isNavigating ? .fitness : .otherNavigation
        manager.distanceFilter = isNavigating ? 5 : 100
        let authorized = authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse
        manager.pausesLocationUpdatesAutomatically = !isNavigating
        manager.allowsBackgroundLocationUpdates = isNavigating && authorized
        manager.startUpdatingLocation()
        if isNavigating {
            manager.startUpdatingHeading()
        } else {
            manager.stopUpdatingHeading()
        }
        manager.requestLocation()
    }

    func setNavigating(_ navigating: Bool) {
        isNavigating = navigating
        manager.activityType = navigating ? .fitness : .otherNavigation
        let authorized = authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse
        manager.allowsBackgroundLocationUpdates = navigating && authorized
        manager.desiredAccuracy = navigating
            ? kCLLocationAccuracyBestForNavigation
            : kCLLocationAccuracyHundredMeters
        manager.distanceFilter = navigating ? 5 : 100
        manager.pausesLocationUpdatesAutomatically = !navigating
        if navigating {
            manager.startUpdatingHeading()
        } else {
            manager.stopUpdatingHeading()
        }
    }

    func stopUpdatingLocation() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    private func updateAccuracy() {
        manager.desiredAccuracy = isNavigating
            ? kCLLocationAccuracyBestForNavigation
            : kCLLocationAccuracyHundredMeters
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last,
              loc.horizontalAccuracy > 0,
              abs(loc.timestamp.timeIntervalSinceNow) < 120 else { return }
        userLocation = loc
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        heading = newHeading
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways {
            startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Location updates may fail temporarily (e.g., denied mid-session); handled by CLLocationManager retry logic.
    }
}
