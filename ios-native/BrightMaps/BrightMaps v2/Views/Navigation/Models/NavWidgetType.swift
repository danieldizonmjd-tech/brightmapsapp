import Foundation
import CoreTransferable
import UniformTypeIdentifiers

enum NavWidgetType: String, CaseIterable, Codable, Identifiable {
    case elevationGrade = "elevation_grade"
    case shade = "shade"
    case speedDirection = "speed_direction"
    case weather = "weather"
    case calories = "calories"
    case comfortScore = "comfort_score"
    case hydration = "hydration"
    case greenCanopy = "green_canopy"
    case airQuality = "air_quality"
    case transitPulse = "transit_pulse"
    case sunAngle = "sun_angle"
    case safetyScore = "safety_score"
    case bikeSpeed = "bike_speed"
    case rideDistance = "ride_distance"

    static var allCases: [NavWidgetType] {
        [
            .comfortScore,
            .shade,
            .weather,
            .transitPulse,
            .safetyScore,
            .airQuality,
            .bikeSpeed,
            .rideDistance,
            .speedDirection,
            .hydration,
            .greenCanopy,
            .elevationGrade,
            .calories
        ]
    }

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .elevationGrade: return "Elevation"
        case .shade: return "Shade Ahead"
        case .speedDirection: return "Wind"
        case .weather: return "UV Index"
        case .calories: return "Active Calories"
        case .comfortScore: return "Comfort Score"
        case .hydration: return "Humidity"
        case .greenCanopy: return "Pollen"
        case .airQuality: return "Air Quality"
        case .transitPulse: return "Steps Today"
        case .sunAngle: return "Sun Angle"
        case .safetyScore: return "Heart Rate"
        case .bikeSpeed: return "Bike Speed"
        case .rideDistance: return "Ride Distance"
        }
    }

    var systemIconName: String {
        switch self {
        case .elevationGrade: return "mountain.2"
        case .shade: return "tree"
        case .speedDirection: return "wind"
        case .weather: return "sun.max"
        case .calories: return "flame"
        case .comfortScore: return "figure.walk.circle"
        case .hydration: return "humidity"
        case .greenCanopy: return "leaf"
        case .airQuality: return "aqi.medium"
        case .transitPulse: return "figure.walk"
        case .sunAngle: return "sun.max.fill"
        case .safetyScore: return "heart"
        case .bikeSpeed: return "speedometer"
        case .rideDistance: return "bicycle"
        }
    }

    /// Apple Guideline 2.5.1 requires HealthKit-derived data to be clearly
    /// identified in the UI. These three widgets read live values from
    /// HealthKit (heart rate, step count, active energy) — the label needs a
    /// visible source marker wherever that data is actually shown, not just
    /// in the Settings connection toggle three taps away.
    var isHealthKitSourced: Bool {
        switch self {
        case .safetyScore, .transitPulse, .calories: return true
        default: return false
        }
    }

    var accentHex: String {
        switch self {
        case .elevationGrade: return "#2E7D72"
        case .shade: return "#3A7A4A"
        case .speedDirection: return "#1E5A7A"
        case .weather: return "#7A5A1A"
        case .calories: return "#7A2A2A"
        case .comfortScore: return "#2E7D72"
        case .hydration: return "#1E5A7A"
        case .greenCanopy: return "#639922"
        case .airQuality: return "#5DCAA5"
        case .transitPulse: return "#3B82F6"
        case .sunAngle: return "#F0C060"
        case .safetyScore: return "#3DD68C"
        case .bikeSpeed: return "#2D6A8A"
        case .rideDistance: return "#2E7D72"
        }
    }

    var isPremium: Bool {
        switch self {
        case .calories, .shade, .comfortScore, .hydration, .safetyScore, .transitPulse:
            return true
        case .elevationGrade, .speedDirection, .weather, .greenCanopy, .airQuality,
             .sunAngle, .bikeSpeed, .rideDistance:
            return false
        }
    }

    var requiresHealthKit: Bool {
        switch self {
        case .calories, .transitPulse, .safetyScore:
            return true
        case .elevationGrade, .shade, .speedDirection, .weather, .comfortScore,
             .hydration, .greenCanopy, .airQuality, .sunAngle,
             .bikeSpeed, .rideDistance:
            return false
        }
    }

    var purposeSummary: String {
        switch self {
        case .elevationGrade:
            return "Shows climb or descent ahead."
        case .shade:
            return "Tracks shade in the next route section."
        case .speedDirection:
            return "Shows wind speed and direction."
        case .weather:
            return "Shows the current UV index."
        case .calories:
            return "Shows active calories against goal."
        case .comfortScore:
            return "Condenses route comfort into one glanceable signal."
        case .hydration:
            return "Shows humidity and comfort impact."
        case .greenCanopy:
            return "Shows pollen level and dominant type."
        case .airQuality:
            return "Shows AQI and exposure guidance."
        case .transitPulse:
            return "Shows today's steps against goal."
        case .sunAngle:
            return "Shows sun exposure timing for shade-aware navigation."
        case .safetyScore:
            return "Shows current heart rate zone."
        case .bikeSpeed:
            return "Shows current cycling speed from GPS."
        case .rideDistance:
            return "Shows distance completed on this ride."
        }
    }

    @MainActor
    func isAvailable(in navState: LiveNavState) -> Bool {
        switch self {
        case .shade:
            return navState.hasUsableShadeData
        default:
            return true
        }
    }

    @MainActor
    func unavailableSummary(in navState: LiveNavState) -> String? {
        switch self {
        case .shade where !navState.hasUsableShadeData:
            return nil
        default:
            return nil
        }
    }
}

extension NavWidgetType: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .brightMapsWidget)
    }
}

extension UTType {
    static let brightMapsWidget = UTType(exportedAs: "app.brightmaps.widget")
}
