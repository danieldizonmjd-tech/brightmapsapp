import Foundation
import SwiftUI

enum ClassificationKey: String, Codable {
    case mostDirect = "most_direct"
    case greenest = "greenest"
    case designatedTrail = "designated_trail"
    case lowTraffic = "low_traffic"
    case passesThroughPark = "passes_through_park"
    case canopyWalk = "canopy_walk"
    case shadeOptimized = "shade_optimized"
    case mostlyFlat = "mostly_flat"
    case pavedAllTheWay = "paved_all_the_way"
    case protectedFromTraffic = "protected_from_traffic"
    case waterfront = "waterfront"
    case heritageCulture = "heritage_culture"
}

enum CanopyWalkTier: String, Codable {
    case bronze, silver, gold

    var label: String {
        switch self {
        case .bronze: return "Canopy Walk"
        case .silver: return "Canopy Walk ✦"
        case .gold: return "Canopy Walk ✦✦"
        }
    }

    var color: Color {
        switch self {
        case .bronze: return Color(hex: "#8B6914")
        case .silver: return Color(hex: "#1A6E3A")
        case .gold: return Color(hex: "#D4A843")
        }
    }
}

struct RouteClassification: Codable, Identifiable, Equatable {
    var id: String { key.rawValue }
    let key: ClassificationKey
    let confidence: Double
    let displayLabel: String
    let displaySublabel: String?
    let displayPriority: Int
    let badgeColorHex: String
    let badgeIcon: String
    let isTimeSensitive: Bool
    let validForDepartureTime: Date?
    let enrichmentLabel: String?
    let canopyTier: CanopyWalkTier?
    let shadeType: String?
    let mode: String

    var badgeColor: Color { Color(hex: badgeColorHex) }

    enum CodingKeys: String, CodingKey {
        case key, confidence, mode
        case displayLabel = "display_label"
        case displaySublabel = "display_sublabel"
        case displayPriority = "display_priority"
        case badgeColorHex = "badge_color_hex"
        case badgeIcon = "badge_icon"
        case isTimeSensitive = "is_time_sensitive"
        case validForDepartureTime = "valid_for_departure_time"
        case enrichmentLabel = "enrichment_label"
        case canopyTier = "canopy_tier"
        case shadeType = "shade_type"
    }

    init(
        key: ClassificationKey,
        confidence: Double,
        displayLabel: String,
        displaySublabel: String?,
        displayPriority: Int,
        badgeColorHex: String,
        badgeIcon: String,
        isTimeSensitive: Bool,
        validForDepartureTime: Date?,
        enrichmentLabel: String?,
        canopyTier: CanopyWalkTier?,
        shadeType: String?,
        mode: String
    ) {
        self.key = key
        self.confidence = confidence
        self.displayLabel = displayLabel
        self.displaySublabel = displaySublabel
        self.displayPriority = displayPriority
        self.badgeColorHex = badgeColorHex
        self.badgeIcon = badgeIcon
        self.isTimeSensitive = isTimeSensitive
        self.validForDepartureTime = validForDepartureTime
        self.enrichmentLabel = enrichmentLabel
        self.canopyTier = canopyTier
        self.shadeType = shadeType
        self.mode = Self.canonicalMode(mode)
    }

    init?(json: [String: Any]) {
        guard let keyRaw = json["key"] as? String,
              let key = ClassificationKey(rawValue: keyRaw) else {
            return nil
        }
        self.init(
            key: key,
            confidence: Self.numeric(json["confidence"]) ?? 0,
            displayLabel: json["display_label"] as? String ?? key.defaultDisplayLabel,
            displaySublabel: json["display_sublabel"] as? String,
            displayPriority: Int((Self.numeric(json["display_priority"]) ?? 99).rounded()),
            badgeColorHex: json["badge_color_hex"] as? String ?? key.defaultBadgeColorHex,
            badgeIcon: json["badge_icon"] as? String ?? key.defaultBadgeIcon,
            isTimeSensitive: (json["is_time_sensitive"] as? Bool) ?? false,
            validForDepartureTime: Self.parseDate(json["valid_for_departure_time"] as? String),
            enrichmentLabel: json["enrichment_label"] as? String,
            canopyTier: (json["canopy_tier"] as? String).flatMap(CanopyWalkTier.init(rawValue:)),
            shadeType: json["shade_type"] as? String,
            mode: json["mode"] as? String ?? "pedestrian"
        )
    }

    private static func canonicalMode(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "cycling", "bicycling", "bike", "cyclist": return "cyclist"
        default: return "pedestrian"
        }
    }

    private static func numeric(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) { return date }
        return ISO8601DateFormatter().date(from: raw)
    }
}

struct RouteClassificationResult: Codable {
    let routeId: String
    let mode: String
    let classifications: [RouteClassification]
    let adaAccessible: Bool
    let adaDataComplete: Bool
    let classifiedAt: Date
    let departureTimeUsed: Date?
    let lowOsmCoverageWarning: Bool
    let classificationDegraded: Bool

    enum CodingKeys: String, CodingKey {
        case classifications, mode
        case routeId = "route_id"
        case adaAccessible = "ada_accessible"
        case adaDataComplete = "ada_data_complete"
        case classifiedAt = "classified_at"
        case departureTimeUsed = "departure_time_used"
        case lowOsmCoverageWarning = "low_osm_coverage_warning"
        case classificationDegraded = "classification_degraded"
    }
}

extension ClassificationKey {
    var defaultDisplayLabel: String {
        switch self {
        case .mostDirect: return "Most direct"
        case .greenest: return "Greenest"
        case .designatedTrail: return "Trail route"
        case .lowTraffic: return "Low traffic"
        case .passesThroughPark: return "Park route"
        case .canopyWalk: return "Canopy walk"
        case .shadeOptimized: return "Shade optimized"
        case .mostlyFlat: return "Mostly flat"
        case .pavedAllTheWay: return "Paved route"
        case .protectedFromTraffic: return "Protected route"
        case .waterfront: return "Waterfront"
        case .heritageCulture: return "Historic route"
        }
    }

    var defaultBadgeColorHex: String {
        switch self {
        case .shadeOptimized, .canopyWalk, .greenest, .passesThroughPark:
            return "#1A6E3A"
        case .designatedTrail, .protectedFromTraffic, .lowTraffic:
            return "#0F6E56"
        case .mostlyFlat, .pavedAllTheWay, .mostDirect:
            return "#5A9E87"
        case .waterfront:
            return "#2F80ED"
        case .heritageCulture:
            return "#D4A843"
        }
    }

    var defaultBadgeIcon: String {
        switch self {
        case .shadeOptimized: return "sun.max.fill"
        case .canopyWalk: return "tree.fill"
        case .greenest: return "leaf.fill"
        case .designatedTrail: return "figure.hiking"
        case .lowTraffic: return "car.fill"
        case .passesThroughPark: return "parkingsign.circle.fill"
        case .mostDirect: return "arrow.up.right"
        case .mostlyFlat: return "speedometer"
        case .pavedAllTheWay: return "road.lanes"
        case .protectedFromTraffic: return "shield.fill"
        case .waterfront: return "water.waves"
        case .heritageCulture: return "building.columns.fill"
        }
    }

    var plainLanguageExplanation: String {
        switch self {
        case .shadeOptimized:
            return "We mapped likely shade from trees and buildings for your departure time, then checked how much of this route stays covered."
        case .canopyWalk:
            return "This route passes through areas with strong overhead tree cover, which can make the trip feel cooler than open streets nearby."
        case .designatedTrail:
            return "Most of this route follows dedicated paths or trails instead of ordinary road-adjacent streets."
        case .lowTraffic:
            return "This route favors quieter streets and calmer roads, away from the fastest or busiest traffic."
        case .passesThroughPark:
            return "Your route goes through a named park, with meaningful time inside the green space."
        case .mostDirect:
            return "This is the route with the least extra distance compared with a straight line to your destination."
        case .mostlyFlat:
            return "This route has little elevation change and avoids meaningful climbs where the data shows them."
        case .pavedAllTheWay:
            return "The mapped surfaces along this route are paved or smooth enough for a predictable ride or walk."
        case .protectedFromTraffic:
            return "Most of this route uses paths or infrastructure separated from vehicle traffic."
        case .waterfront:
            return "This route stays near a river, lake, canal, or other qualifying water feature for a significant stretch."
        case .heritageCulture:
            return "Historic sites, museums, galleries, or cultural landmarks are close to this route."
        case .greenest:
            return "Among the route options, this one has stronger tree canopy and park overlap."
        }
    }

    var dataSourceExplanation: String {
        switch self {
        case .shadeOptimized:
            return "Computed from satellite tree canopy data, building geometry, and the selected departure time."
        case .canopyWalk:
            return "Based on NLCD satellite tree canopy coverage sampled near the route."
        case .designatedTrail:
            return "Sourced from OpenStreetMap path, footway, cycleway, and bicycle designation tags."
        case .lowTraffic:
            return "Calculated from road class, lanes, speed tags, traffic calming, and time of day."
        case .passesThroughPark:
            return "Checked against park polygons to confirm the route enters the park boundary."
        case .mostDirect:
            return "Calculated from route distance, estimated travel time, and straight-line distance."
        case .mostlyFlat:
            return "Based on the elevation profile and maximum grade along the route."
        case .pavedAllTheWay:
            return "Based on mapped surface tags such as asphalt, concrete, paving stones, and compacted paths."
        case .protectedFromTraffic:
            return "Based on separated path, cycleway, footway, and protected-infrastructure tags."
        case .waterfront:
            return "Checked against waterway and water-body geometry near the route."
        case .heritageCulture:
            return "Based on mapped historic, tourism, amenity, and cultural points near the route."
        case .greenest:
            return "Combines tree canopy coverage and park overlap along the route."
        }
    }
}
