import Foundation
import CoreLocation
import Observation

enum FeatureError: Error {
    case proRequired(String)
}

@Observable
@MainActor
final class SavedRoutesManager {
    static let shared = SavedRoutesManager()

    private let defaults = UserDefaults.standard
    private let savedRoutesKey = "brightmaps.saved_routes"
    private let tripLogKey = "brightmaps.trip_log"
    private let savedLocationsKey = "brightmaps.saved_locations"
    private let cacheExpiryDays = 7

    var savedRoutes: [SavedRoute] = []
    var tripLog: [TripLogEntry] = []
    var savedLocations: [SavedLocation] = []

    private init() {
        load()
        purgeExpiredCache()
    }

    func save(route: Route, name: String) async throws {
        guard FeatureGate.isEnabled(.savedRoutes) else {
            throw FeatureError.proRequired("savedRoutes")
        }
        let saved = SavedRoute(
            name: name,
            originName: "Current location",
            destinationName: route.name ?? route.type.displayName,
            distanceMiles: route.distanceMiles,
            estimatedMinutes: route.durationMinutes,
            shadePercent: Double(route.shadeScore),
            canopyPercent: Double(route.greenScore),
            gradeLabel: route.elevationGainFt <= 20 ? "Mostly flat" : "Includes a climb",
            preferenceUsed: route.type.displayName,
            isFavorite: false,
            encodedPolyline: GooglePolylineEncoder.encode(route.polylineCoords),
            transportMode: "walking",
            tags: []
        )
        savedRoutes.insert(saved, at: 0)
        persist()
    }

    func logTrip(_ route: Route, startedAt: Date, completedAt: Date, weatherSummary: String) async {
        guard FeatureGate.isEnabled(.tripLogbook) else { return }
        let duration = max(1, Int(completedAt.timeIntervalSince(startedAt) / 60))
        let entry = TripLogEntry(
            routeName: route.name ?? route.type.displayName,
            originName: "Current location",
            destinationName: route.name ?? route.type.displayName,
            startedAt: startedAt,
            endedAt: completedAt,
            distanceMiles: route.distanceMiles,
            durationMinutes: duration,
            averageShadePercent: Double(route.shadeScore),
            averageComfortScore: Int(route.comfortScore.total.rounded()),
            caloriesBurned: Int(route.distanceMiles * 90),
            averageSpeedMPH: route.distanceMiles / max(Double(duration) / 60.0, 0.1),
            peakGradePercent: 0,
            transportMode: "walking",
            weatherSummary: weatherSummary,
            encodedPolyline: GooglePolylineEncoder.encode(route.polylineCoords),
            dominantShadeSource: route.shadeDataLabel,
            shadeDataConfidence: route.shadeConfidence
        )
        tripLog.insert(entry, at: 0)
        persist()
    }

    func saveLocation(_ place: Place, label: String) async throws {
        guard FeatureGate.isEnabled(.savedLocations) else {
            throw FeatureError.proRequired("savedLocations")
        }
        let location = SavedLocation(
            name: place.name,
            subtitle: label,
            fullAddress: place.address,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            sfSymbol: "mappin.circle.fill",
            colorHex: "#1A6E3A"
        )
        savedLocations.insert(location, at: 0)
        persist()
    }

    func purgeExpiredCache() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -cacheExpiryDays, to: Date()) ?? Date()
        savedRoutes = savedRoutes.filter { $0.createdAt >= cutoff || $0.isFavorite }
        persist()
    }

    private func load() {
        if let data = defaults.data(forKey: savedRoutesKey),
           let decoded = try? JSONDecoder().decode([SavedRoute].self, from: data) {
            savedRoutes = decoded
        }
        if let data = defaults.data(forKey: tripLogKey),
           let decoded = try? JSONDecoder().decode([TripLogEntry].self, from: data) {
            tripLog = decoded
        }
        if let data = defaults.data(forKey: savedLocationsKey),
           let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) {
            savedLocations = decoded
        }
    }

    private func persist() {
        let encoder = JSONEncoder()
        defaults.set(try? encoder.encode(savedRoutes), forKey: savedRoutesKey)
        defaults.set(try? encoder.encode(tripLog), forKey: tripLogKey)
        defaults.set(try? encoder.encode(savedLocations), forKey: savedLocationsKey)
    }
}
