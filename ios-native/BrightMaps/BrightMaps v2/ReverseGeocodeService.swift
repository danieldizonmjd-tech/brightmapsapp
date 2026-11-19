import CoreLocation

final class ReverseGeocodeService {

    static let shared = ReverseGeocodeService()

    private let geocoder = CLGeocoder()
    private var lastLocation: CLLocation?
    private var lastTime: Date?
    private let distanceThreshold: CLLocationDistance = 50
    private let timeThreshold: TimeInterval = 10

    private init() {}

    func reverseGeocode(_ location: CLLocation) async -> String? {
        guard shouldGeocode(location) else { return nil }

        do {
            #if DEBUG
            APIUsageTracker.shared.track(.reverseGeocode)
            #endif
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            guard let placemark = placemarks.first else { return nil }

            let components = [
                placemark.name,
                placemark.thoroughfare,
                placemark.locality
            ].compactMap { $0 }
            .compactMap { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }

            return components.first
        } catch {
            return nil
        }
    }

    private func shouldGeocode(_ location: CLLocation) -> Bool {
        let now = Date()
        if let lastLocation, let lastTime {
            guard location.distance(from: lastLocation) > distanceThreshold else { return false }
            guard now.timeIntervalSince(lastTime) > timeThreshold else { return false }
        }
        self.lastLocation = location
        self.lastTime = now
        return true
    }
}
