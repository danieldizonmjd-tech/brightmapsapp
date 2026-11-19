import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class PollenViewModel {
    private(set) var forecast: [PollenDayForecast] = []
    private(set) var todaySummary: String = ""
    private(set) var isLoading = false
    private(set) var userProfile: UserPollenProfile = UserPollenProfile()

    struct PollenDayForecast: Identifiable, Equatable {
        let id: String
        let date: String
        let treeDescription: String
        let grassDescription: String
        let weedDescription: String
        let overallDescription: String
        let treeSeverity: String
        let grassSeverity: String
        let weedSeverity: String
        let plants: [PlantDetail]
    }

    struct PlantDetail: Identifiable, Equatable {
        let id: String
        let name: String
        let inSeason: Bool
        let severity: String
        let description: String
    }

    func load(for coordinate: CLLocationCoordinate2D) async {
        guard FeatureGate.isEnabled(.pollenDisplay) else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let data = try await BrightMapsAPI.fetchPollenForecast(
                lat: coordinate.latitude,
                lng: coordinate.longitude
            )
            forecast = parse(data)
            todaySummary = forecast.first?.overallDescription ?? "Pollen data is unavailable right now"
        } catch {
            todaySummary = "Pollen data is unavailable right now"
        }
    }

    func personalAlert(for day: PollenDayForecast) -> String? {
        if userProfile.treeSensitivity == .severe && ["moderate", "high", "very_high"].contains(day.treeSeverity) {
            return "Tree pollen is elevated today — take precautions before heading out"
        }
        if userProfile.grassSensitivity == .severe && ["moderate", "high", "very_high"].contains(day.grassSeverity) {
            return "Grass pollen is elevated today — consider a lower-exposure route"
        }
        if userProfile.weedSensitivity == .severe && ["moderate", "high", "very_high"].contains(day.weedSeverity) {
            return "Weed pollen is elevated today — a quieter route may feel better"
        }
        return nil
    }

    private func parse(_ data: [String: Any]) -> [PollenDayForecast] {
        guard let rawDays = data["forecast"] as? [[String: Any]] else { return [] }
        return rawDays.enumerated().map { index, raw in
            let pollenTypes = raw["pollen_types"] as? [String: [String: Any]] ?? [:]
            let tree = pollenTypes["tree"] ?? [:]
            let grass = pollenTypes["grass"] ?? [:]
            let weed = pollenTypes["weed"] ?? [:]
            let plants = (raw["plants"] as? [[String: Any]] ?? []).map { plant in
                PlantDetail(
                    id: plant["id"] as? String ?? plant["code"] as? String ?? UUID().uuidString,
                    name: plant["name"] as? String ?? "Plant pollen",
                    inSeason: plant["in_season"] as? Bool ?? false,
                    severity: Self.normalizedSeverity(
                        plant["severity"] as? String
                            ?? plant["category"] as? String
                            ?? (plant["index"] as? Int).map(String.init)
                    ),
                    description: plant["description"] as? String ?? ""
                )
            }
            return PollenDayForecast(
                id: "pollen-\(index)",
                date: Self.dateString(from: raw["date"]),
                treeDescription: tree["human_description"] as? String ?? "Tree pollen data is unavailable",
                grassDescription: grass["human_description"] as? String ?? "Grass pollen data is unavailable",
                weedDescription: weed["human_description"] as? String ?? "Weed pollen data is unavailable",
                overallDescription: raw["overall_description"] as? String ?? "Pollen data is unavailable right now",
                treeSeverity: Self.normalizedSeverity(tree["severity"] as? String ?? tree["category"] as? String),
                grassSeverity: Self.normalizedSeverity(grass["severity"] as? String ?? grass["category"] as? String),
                weedSeverity: Self.normalizedSeverity(weed["severity"] as? String ?? weed["category"] as? String),
                plants: plants
            )
        }
    }

    private static func normalizedSeverity(_ value: String?) -> String {
        let cleaned = (value ?? "none")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        switch cleaned {
        case "5", "very_high": return "very_high"
        case "4", "high": return "high"
        case "3", "moderate": return "moderate"
        case "2", "low": return "low"
        case "1", "very_low": return "very_low"
        default: return "none"
        }
    }

    private static func dateString(from value: Any?) -> String {
        guard let dict = value as? [String: Any],
              let month = dict["month"] as? Int,
              let day = dict["day"] as? Int else {
            return "Upcoming day"
        }
        return "\(month)/\(day)"
    }
}
