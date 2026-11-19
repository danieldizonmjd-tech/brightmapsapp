import Foundation
import CoreLocation

// MARK: - BrightMapsAPI
// MARK: Integration Note
// Replace stub implementations with real Google Maps Directions API, Google Places API,
// and a custom environmental data endpoint. See Section 11 of the project spec for
// full integration details (auth, request/response models, error handling).

enum BrightMapsAPIError: Error, LocalizedError {
    case networkUnavailable
    case invalidResponse
    case notFound

    var errorDescription: String? {
        switch self {
        case .networkUnavailable: return "No internet connection."
        case .invalidResponse:    return "Unexpected server response."
        case .notFound:           return "Resource not found."
        }
    }
}

struct BrightMapsAPI {

    // MARK: - fetchRoutes
    // MARK: Integration: Replace with URLSession call to
    // https://maps.googleapis.com/maps/api/directions/json with walking mode,
    // then map DirectionsResult → [Route]. Add transit and walking polyline decoding.
    static func fetchRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: String
    ) async throws -> [Route] {
        try await Task.sleep(nanoseconds: 150_000_000)

        let coords: [CLLocationCoordinate2D] = [origin, destination]

        let greenest = Route(
            id: UUID(), type: .greenest,
            polylineCoords: intermediateCoords(from: origin, to: destination, count: 4),
            durationMinutes: 24, distanceMiles: 1.4,
            shadeScore: 68, aqiScore: 38, noiseScore: 22, greenScore: 82,
            isRecommended: true
        )
        let fastest = Route(
            id: UUID(), type: .fastest,
            polylineCoords: coords,
            durationMinutes: 19, distanceMiles: 1.1,
            shadeScore: 31, aqiScore: 55, noiseScore: 61, greenScore: 40,
            isRecommended: false
        )
        let shadiest = Route(
            id: UUID(), type: .shadiest,
            polylineCoords: intermediateCoords(from: origin, to: destination, count: 5),
            durationMinutes: 27, distanceMiles: 1.5,
            shadeScore: 82, aqiScore: 41, noiseScore: 28, greenScore: 75,
            isRecommended: false
        )
        return [greenest, fastest, shadiest]
    }

    // MARK: - autocomplete
    // MARK: Integration: Replace with Google Places Autocomplete API:
    // https://maps.googleapis.com/maps/api/place/autocomplete/json
    // Map AutocompletePrediction → [Place], using placeId for subsequent detail fetch.
    static func autocomplete(query: String) async throws -> [Place] {
        try await Task.sleep(nanoseconds: 300_000_000)
        guard !query.isEmpty else { return [] }
        let q = query.lowercased()
        return Place.hardcodedPlaces.filter {
            $0.name.lowercased().contains(q) || $0.address.lowercased().contains(q)
        }
    }

    // MARK: - fetchPlaceDetail
    // MARK: Integration: Replace with Google Places Details API:
    // https://maps.googleapis.com/maps/api/place/details/json?place_id=...
    // Map PlaceResult → Place (photos, openingHours, rating, etc.).
    static func fetchPlaceDetail(placeId: String) async throws -> Place {
        try await Task.sleep(nanoseconds: 100_000_000)
        guard let place = Place.hardcodedPlaces.first else {
            throw BrightMapsAPIError.notFound
        }
        return place
    }

    // MARK: - fetchEnvironment
    // MARK: Integration: Replace with proprietary or third-party environmental API
    // (AirNow for AQI, Solcast for shade, custom noise model).
    // Cache responses locally with 15-min TTL keyed by (lat, lng) grid cell.
    static func fetchEnvironment(lat: Double, lng: Double) async throws -> EnvironmentConditions {
        try await Task.sleep(nanoseconds: 100_000_000)
        return EnvironmentConditions(
            aqi: 42,
            aqiLabel: "Good",
            shadePercent: 68,
            noiseLevel: "Low",
            uvIndex: 6
        )
    }

    // MARK: - Helpers
    private static func intermediateCoords(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        count: Int
    ) -> [CLLocationCoordinate2D] {
        var coords = [origin]
        let latOffset = (destination.latitude  - origin.latitude)  / Double(count - 1)
        let lngOffset = (destination.longitude - origin.longitude) / Double(count - 1)
        // Add a slight perpendicular bulge for visual differentiation
        let bulge = (Double(count) - 2.0) * 0.0015
        for i in 1..<(count - 1) {
            let t = Double(i) / Double(count - 1)
            coords.append(CLLocationCoordinate2D(
                latitude:  origin.latitude  + latOffset  * Double(i) + bulge * sin(.pi * t),
                longitude: origin.longitude + lngOffset  * Double(i) + bulge * cos(.pi * t)
            ))
        }
        coords.append(destination)
        return coords
    }
}
