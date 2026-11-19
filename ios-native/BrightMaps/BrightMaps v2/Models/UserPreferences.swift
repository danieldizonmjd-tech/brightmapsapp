import Foundation
import SwiftUI
import Combine

// MARK: - Part 4b: Fitzpatrick Skin Type

/// Fitzpatrick phototype scale for personalized UV burn-time calculations.
enum FitzpatrickSkinType: String, CaseIterable, Codable, Identifiable {
    case type1 = "I"
    case type2 = "II"
    case type3 = "III"
    case type4 = "IV"
    case type5 = "V"
    case type6 = "VI"

    var id: String { rawValue }

    var displayName: String { "Type \(rawValue)" }

    var description: String {
        switch self {
        case .type1: return "Very fair · Always burns"
        case .type2: return "Fair · Usually burns"
        case .type3: return "Medium · Sometimes burns"
        case .type4: return "Olive · Rarely burns"
        case .type5: return "Brown · Very rarely burns"
        case .type6: return "Dark · Almost never burns"
        }
    }

    // Minimal Erythemal Dose (standard UV units)
    var medValue: Double {
        switch self {
        case .type1: return 2.5
        case .type2: return 3.0
        case .type3: return 4.0
        case .type4: return 5.0
        case .type5: return 8.0
        case .type6: return 10.0
        }
    }

    var swatchColor: Color {
        switch self {
        case .type1: return Color(hex: "FFE8D6")
        case .type2: return Color(hex: "F3C9A0")
        case .type3: return Color(hex: "D4956A")
        case .type4: return Color(hex: "A0674B")
        case .type5: return Color(hex: "6B3F2A")
        case .type6: return Color(hex: "3D1C0E")
        }
    }

    var borderColor: Color {
        switch self {
        case .type1, .type2: return Color.black.opacity(0.15)
        default: return Color.clear
        }
    }

    /// Unprotected burn time in minutes at a given UV index.
    /// Formula: burnTime = MED / (UVI × 0.025)
    func burnMinutes(uvIndex: Double) -> Int {
        guard uvIndex > 0 else { return 999 }
        return max(1, Int((medValue / (uvIndex * 0.025)).rounded()))
    }
}

// MARK: - Part 4c: Allergy Types

enum AllergyType: String, CaseIterable, Codable, Identifiable {
    case treePollen = "tree"
    case grassPollen = "grass"
    case weedPollen = "weed"
    case mold = "mold"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .treePollen: return "Tree pollen"
        case .grassPollen: return "Grass pollen"
        case .weedPollen: return "Weed pollen"
        case .mold: return "Mold & spores"
        }
    }

    var icon: String {
        switch self {
        case .treePollen: return "tree.fill"
        case .grassPollen: return "leaf.fill"
        case .weedPollen: return "leaf.circle.fill"
        case .mold: return "cloud.drizzle.fill"
        }
    }

    var color: Color {
        switch self {
        case .treePollen: return Color(hex: "2D6A4F")
        case .grassPollen: return Color(hex: "52B788")
        case .weedPollen: return Color(hex: "74C69D")
        case .mold: return Color(hex: "7FB3D3")
        }
    }
}

// MARK: - Walking Priorities

enum WalkingPriority: String, CaseIterable, Codable, Identifiable {
    case stayingCool = "cool"
    case avoidingSunburn = "sunburn"
    case avoidingCrime = "safety"
    case denseTreeCanopy = "canopy"
    case cleanAir = "clean_air"
    case lowPollen = "low_pollen"
    case easierHills = "low_elevation"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stayingCool: return "Staying cool"
        case .avoidingSunburn: return "Avoiding sunburn"
        case .avoidingCrime: return "Avoiding crime"
        case .denseTreeCanopy: return "Dense tree canopy"
        case .cleanAir: return "Cleaner air"
        case .lowPollen: return "Low pollen"
        case .easierHills: return "Easier hills"
        }
    }

    var icon: String {
        switch self {
        case .stayingCool: return "thermometer.sun.fill"
        case .avoidingSunburn: return "sun.max.fill"
        case .avoidingCrime: return "shield.fill"
        case .denseTreeCanopy: return "tree.fill"
        case .cleanAir: return "wind"
        case .lowPollen: return "leaf.circle.fill"
        case .easierHills: return "mountain.2.fill"
        }
    }

    var color: Color {
        switch self {
        case .stayingCool: return .pulseBlue
        case .avoidingSunburn: return .uvOrange
        case .avoidingCrime: return .dangerRed
        case .denseTreeCanopy: return .forestGreen
        case .cleanAir: return .skyBlue
        case .lowPollen: return .sageGreen
        case .easierHills: return .brightAmber
        }
    }
}

// MARK: - Route extensions for personal preferences

extension Route {

    // MARK: Part 4b — UV personal risk

    /// Human-language UV statement personalized to the user's skin type.
    /// Returns nil when UV is low (< 6) or no meaningful risk exists.
    func personalUVStatement(uvIndex: Double, skinType: FitzpatrickSkinType) -> String? {
        guard uvIndex >= 6 else { return nil }
        let burnCap = skinType.burnMinutes(uvIndex: uvIndex)
        let sun = directSunMinutes
        if sun <= 1 {
            return "Keeps you under 1 min of direct UV — well within your safe window."
        } else if sun < burnCap {
            return "~\(sun) min of direct sun · Your skin type (Type \(skinType.rawValue)) burns in ~\(burnCap) min unprotected."
        } else {
            return "⚠️ ~\(sun) min of direct sun exceeds your ~\(burnCap)-min burn window. Apply SPF."
        }
    }

    // MARK: Part 4c — Pollen proxy

    /// True when AQI score is clean enough to qualify as a low-pollen-exposure route.
    /// aqiScore is 0–100 where lower = cleaner air (Route model convention).
    var isLowPollenRoute: Bool { aqiScore < 45 }

    // MARK: Part 4d — Safety / night mode

    /// True when safety infrastructure score is high enough to be called well-lit.
    var isWellLit: Bool { safetyScore >= 65 }

    // MARK: Part 4e — Calorie estimate

    /// Estimated calories burned walking this route (70 kg reference weight).
    func estimatedCalories(weightKg: Double = 70) -> Int {
        let distanceKm = Double(steps.reduce(0) { $0 + $1.distanceMeters }) / 1000.0
        let baseMET = 3.5
        let elevationBonus = min(2.0, Double(elevationGainFt) / 100.0 * 0.3)
        let durationHours = Double(durationMinutes) / 60.0
        // Use distance if steps are empty (fallback using average 1.4 m/s walk speed)
        let effectiveDuration = steps.isEmpty ? Double(durationMinutes) / 60.0 : durationHours
        _ = distanceKm
        return max(0, Int(((baseMET + elevationBonus) * weightKg * effectiveDuration).rounded()))
    }

    /// Human-readable calorie difference vs. a comparison route.
    func calorieDifferenceText(vs other: Route) -> String? {
        let diff = estimatedCalories() - other.estimatedCalories()
        guard abs(diff) >= 5 else { return nil }
        return diff > 0
            ? "Burns ~\(abs(diff)) more cal (hillier effort)"
            : "Saves ~\(abs(diff)) cal vs. the faster route"
    }
}

// MARK: - Night-time detection

extension Date {
    /// Simplified night detection: before 7am or at/after 8pm local time.
    var isNightTime: Bool {
        let hour = Calendar.current.component(.hour, from: self)
        return hour < 7 || hour >= 20
    }
}

// MARK: - Phase 5 User Preferences

final class UserPreferences: ObservableObject, Codable {
    @Published var hasCompletedOnboarding: Bool = false
    @Published var hasCompletedTooltipTour: Bool = false

    @Published var routePriorities: [RoutePriority] = [.shade, .flatTerrain]
    @Published var defaultTransportMode: TransportMode = .walking
    @Published var initialWidgetSlots: [NavWidgetType?] = [.comfortScore, .weather, nil, nil]

    @Published var weightLbs: Double = 160
    @Published var heightInches: Double = 68
    @Published var ageYears: Int = 30
    @Published var biologicalSex: BiologicalSex = .preferNotToSay
    @Published var healthKitAuthorized: Bool = false

    @Published var homeLocation: SavedLocation?
    @Published var workLocation: SavedLocation?
    @Published var schoolLocation: SavedLocation?
    @Published var customLocations: [SavedLocation] = []

    enum RoutePriority: String, Codable, CaseIterable, Identifiable {
        var id: String { rawValue }

        case shade
        case flatTerrain
        case greenPaths
        case quietStreets
        case cleanAir
        case fastest

        var label: String {
            switch self {
            case .shade: return "Staying shaded"
            case .flatTerrain: return "Avoiding hills"
            case .greenPaths: return "Green paths"
            case .quietStreets: return "Quiet streets"
            case .cleanAir: return "Clean air"
            case .fastest: return "Fastest route"
            }
        }

        var sfSymbol: String {
            switch self {
            case .shade: return "sun.haze.fill"
            case .flatTerrain: return "mountain.2"
            case .greenPaths: return "leaf.fill"
            case .quietStreets: return "waveform.slash"
            case .cleanAir: return "aqi.low"
            case .fastest: return "hare.fill"
            }
        }
    }

    enum TransportMode: String, Codable, CaseIterable, Identifiable {
        var id: String { rawValue }

        case walking
        case cycling
        case transit

        var label: String {
            switch self {
            case .walking: return "Walking"
            case .cycling: return "Cycling"
            case .transit: return "Transit"
            }
        }

        var sfSymbol: String {
            switch self {
            case .walking: return "figure.walk"
            case .cycling: return "bicycle"
            case .transit: return "bus.fill"
            }
        }

        var description: String {
            switch self {
            case .walking: return "Shade-optimized walking routes"
            case .cycling: return "Comfortable cycling paths"
            case .transit: return "Multi-modal with transit stops"
            }
        }

        var appTravelMode: TravelMode {
            switch self {
            case .walking: return .walking
            case .cycling: return .bicycling
            case .transit: return .transit
            }
        }
    }

    enum BiologicalSex: String, Codable, CaseIterable {
        case male
        case female
        case preferNotToSay

        var label: String {
            switch self {
            case .male: return "Male"
            case .female: return "Female"
            case .preferNotToSay: return "Prefer not to say"
            }
        }
    }

    static let storageKey = "brightmaps.userPreferences.v1"

    static func load() -> UserPreferences {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let preferences = try? JSONDecoder().decode(UserPreferences.self, from: data)
        else {
            let preferences = UserPreferences()
            preferences.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
            preferences.hasCompletedTooltipTour = UserDefaults.standard.bool(forKey: "hasCompletedTooltourOnboarding")
            return preferences
        }
        preferences.initialWidgetSlots = Self.normalizedSlots(preferences.initialWidgetSlots)
        if UserDefaults.standard.bool(forKey: "hasCompletedTooltourOnboarding") {
            preferences.hasCompletedTooltipTour = true
        }
        return preferences
    }

    func save() {
        initialWidgetSlots = Self.normalizedSlots(initialWidgetSlots)
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
        UserDefaults.standard.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding")
        UserDefaults.standard.set(hasCompletedTooltipTour, forKey: "hasCompletedTooltourOnboarding")
    }

    func clearUserDataForSignOut() {
        homeLocation = nil
        workLocation = nil
        schoolLocation = nil
        customLocations = []
        healthKitAuthorized = false
        save()
    }

    private static func normalizedSlots(_ slots: [NavWidgetType?]) -> [NavWidgetType?] {
        let clipped = Array(slots.prefix(4)).map { $0 == .greenCanopy ? nil : $0 }
        return clipped + Array(repeating: nil, count: max(0, 4 - clipped.count))
    }

    enum CodingKeys: String, CodingKey {
        case hasCompletedOnboarding
        case hasCompletedTooltipTour
        case routePriorities
        case defaultTransportMode
        case initialWidgetSlots
        case weightLbs
        case heightInches
        case ageYears
        case biologicalSex
        case healthKitAuthorized
        case homeLocation
        case workLocation
        case schoolLocation
        case customLocations
    }

    init() {}

    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hasCompletedOnboarding = (try? container.decode(Bool.self, forKey: .hasCompletedOnboarding)) ?? false
        hasCompletedTooltipTour = (try? container.decode(Bool.self, forKey: .hasCompletedTooltipTour)) ?? false
        routePriorities = (try? container.decode([RoutePriority].self, forKey: .routePriorities)) ?? [.shade, .flatTerrain]
        defaultTransportMode = (try? container.decode(TransportMode.self, forKey: .defaultTransportMode)) ?? .walking
        initialWidgetSlots = Self.normalizedSlots((try? container.decode([NavWidgetType?].self, forKey: .initialWidgetSlots)) ?? [.comfortScore, .weather, nil, nil])
        weightLbs = (try? container.decode(Double.self, forKey: .weightLbs)) ?? 160
        heightInches = (try? container.decode(Double.self, forKey: .heightInches)) ?? 68
        ageYears = (try? container.decode(Int.self, forKey: .ageYears)) ?? 30
        biologicalSex = (try? container.decode(BiologicalSex.self, forKey: .biologicalSex)) ?? .preferNotToSay
        healthKitAuthorized = (try? container.decode(Bool.self, forKey: .healthKitAuthorized)) ?? false
        homeLocation = try? container.decode(SavedLocation.self, forKey: .homeLocation)
        workLocation = try? container.decode(SavedLocation.self, forKey: .workLocation)
        schoolLocation = try? container.decode(SavedLocation.self, forKey: .schoolLocation)
        customLocations = (try? container.decode([SavedLocation].self, forKey: .customLocations)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hasCompletedOnboarding, forKey: .hasCompletedOnboarding)
        try container.encode(hasCompletedTooltipTour, forKey: .hasCompletedTooltipTour)
        try container.encode(routePriorities, forKey: .routePriorities)
        try container.encode(defaultTransportMode, forKey: .defaultTransportMode)
        try container.encode(Self.normalizedSlots(initialWidgetSlots), forKey: .initialWidgetSlots)
        try container.encode(weightLbs, forKey: .weightLbs)
        try container.encode(heightInches, forKey: .heightInches)
        try container.encode(ageYears, forKey: .ageYears)
        try container.encode(biologicalSex, forKey: .biologicalSex)
        try container.encode(healthKitAuthorized, forKey: .healthKitAuthorized)
        try container.encodeIfPresent(homeLocation, forKey: .homeLocation)
        try container.encodeIfPresent(workLocation, forKey: .workLocation)
        try container.encodeIfPresent(schoolLocation, forKey: .schoolLocation)
        try container.encode(customLocations, forKey: .customLocations)
    }
}
