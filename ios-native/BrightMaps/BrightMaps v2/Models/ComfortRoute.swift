import Foundation
import CoreLocation

// MARK: - ComfortRoute
/// Represents a route with full comfort analytics from the backend
struct ComfortRoute: Codable, Identifiable {
    let route_id: String
    let name: String?
    let geometry: GeoJSONGeometry
    let analytics: RouteAnalytics
    let is_recommended: Bool
    let recommendation_reason: String?
    
    var id: String { route_id }
}

// MARK: - GeoJSONGeometry
struct GeoJSONGeometry: Codable {
    let type: String
    let coordinates: [[Double]]
    
    var clCoordinates: [CLLocationCoordinate2D] {
        coordinates.compactMap { coordinate in
            guard coordinate.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: coordinate[1], longitude: coordinate[0])
        }
    }
}

// MARK: - RouteAnalytics
struct RouteAnalytics: Codable {
    let distance_m: Float
    let duration_minutes: Int
    let shaded_percentage: Float
    let avg_comfort_score: Float
    let avg_shade_score: Float
    let avg_safety_score: Float
    let avg_noise_score: Float
    let avg_aqi_score: Float
    let avg_green_score: Float
    let grade: String
    let elevation_gain_ft: Int
    let elevation_loss_ft: Int
    let elevation_profile: [ComfortElevationPoint]
    let highlights: [String]
    let warnings: [String]
    let shade_timeline: [ShadeTimepoint]
    let longest_unshaded_stretch_m: Float?
    let microclimate_score: Float
    let heat_delta_f: Float
    let cool_corridor_percent: Float
    let pollen_index: Int
    let pollen_category: String
    let air_quality_label: String
    let air_quality_source: String
    let walk_score: Float
    let best_departure_label: String?
    let multimodal_summary: String?
    let coverage_city: String?
    let shade_data_tier: String
    let shade_data_label: String
    let shade_certified: Bool
    let shade_segment_coloring_enabled: Bool
    let shade_confidence: Float
    let safety_data_available: Bool
    let shade_summary_label: String?
    let shade_summary_narrative: String?
    let dominant_shade_type: String?
    let dominant_shade_label: String?
    let shade_color_hex: String?
    let canopy_available: Bool
    let shadow_available: Bool
    
    // CodingKeys for optional fields with defaults
    enum CodingKeys: String, CodingKey {
        case distance_m, duration_minutes, shaded_percentage
        case avg_comfort_score, avg_shade_score, avg_safety_score
        case avg_noise_score, avg_aqi_score, avg_green_score
        case grade, elevation_gain_ft, elevation_loss_ft, elevation_profile, highlights, warnings, shade_timeline
        case longest_unshaded_stretch_m
        case microclimate_score, heat_delta_f, cool_corridor_percent
        case pollen_index, pollen_category, air_quality_label, air_quality_source
        case walk_score
        case best_departure_label, multimodal_summary, coverage_city
        case shade_data_tier, shade_data_label, shade_certified
        case shade_segment_coloring_enabled, shade_confidence
        case safety_data_available
        case shade_summary_label, shade_summary_narrative
        case dominant_shade_type, dominant_shade_label, shade_color_hex
        case canopy_available, shadow_available
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        distance_m = try container.decode(Float.self, forKey: .distance_m)
        duration_minutes = try container.decode(Int.self, forKey: .duration_minutes)
        shaded_percentage = try container.decode(Float.self, forKey: .shaded_percentage)
        avg_comfort_score = try container.decode(Float.self, forKey: .avg_comfort_score)
        avg_shade_score = try container.decodeIfPresent(Float.self, forKey: .avg_shade_score) ?? 0
        avg_safety_score = try container.decodeIfPresent(Float.self, forKey: .avg_safety_score) ?? 0
        avg_noise_score = try container.decodeIfPresent(Float.self, forKey: .avg_noise_score) ?? 0
        avg_aqi_score = try container.decodeIfPresent(Float.self, forKey: .avg_aqi_score) ?? 0
        avg_green_score = try container.decodeIfPresent(Float.self, forKey: .avg_green_score) ?? 0
        grade = try container.decode(String.self, forKey: .grade)
        elevation_gain_ft = try container.decodeIfPresent(Int.self, forKey: .elevation_gain_ft) ?? 0
        elevation_loss_ft = try container.decodeIfPresent(Int.self, forKey: .elevation_loss_ft) ?? 0
        elevation_profile = try container.decodeIfPresent([ComfortElevationPoint].self, forKey: .elevation_profile) ?? []
        highlights = try container.decodeIfPresent([String].self, forKey: .highlights) ?? []
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
        shade_timeline = try container.decodeIfPresent([ShadeTimepoint].self, forKey: .shade_timeline) ?? []
        longest_unshaded_stretch_m = try container.decodeIfPresent(Float.self, forKey: .longest_unshaded_stretch_m)
        microclimate_score = try container.decodeIfPresent(Float.self, forKey: .microclimate_score) ?? 0
        heat_delta_f = try container.decodeIfPresent(Float.self, forKey: .heat_delta_f) ?? 0
        cool_corridor_percent = try container.decodeIfPresent(Float.self, forKey: .cool_corridor_percent) ?? 0
        pollen_index = try container.decodeIfPresent(Int.self, forKey: .pollen_index) ?? 0
        pollen_category = try container.decodeIfPresent(String.self, forKey: .pollen_category) ?? "Pollen unavailable"
        air_quality_label = try container.decodeIfPresent(String.self, forKey: .air_quality_label) ?? "Air quality unavailable"
        air_quality_source = try container.decodeIfPresent(String.self, forKey: .air_quality_source) ?? "pending"
        walk_score = try container.decodeIfPresent(Float.self, forKey: .walk_score) ?? 0
        best_departure_label = try container.decodeIfPresent(String.self, forKey: .best_departure_label)
        multimodal_summary = try container.decodeIfPresent(String.self, forKey: .multimodal_summary)
        coverage_city = try container.decodeIfPresent(String.self, forKey: .coverage_city)
        shade_data_tier = try container.decodeIfPresent(String.self, forKey: .shade_data_tier) ?? "unknown"
        shade_data_label = try container.decodeIfPresent(String.self, forKey: .shade_data_label) ?? "Shade data unavailable"
        shade_certified = try container.decodeIfPresent(Bool.self, forKey: .shade_certified) ?? false
        shade_segment_coloring_enabled = try container.decodeIfPresent(Bool.self, forKey: .shade_segment_coloring_enabled) ?? false
        shade_confidence = try container.decodeIfPresent(Float.self, forKey: .shade_confidence) ?? 0
        safety_data_available = try container.decodeIfPresent(Bool.self, forKey: .safety_data_available) ?? false
        shade_summary_label = try container.decodeIfPresent(String.self, forKey: .shade_summary_label)
        shade_summary_narrative = try container.decodeIfPresent(String.self, forKey: .shade_summary_narrative)
        dominant_shade_type = try container.decodeIfPresent(String.self, forKey: .dominant_shade_type)
        dominant_shade_label = try container.decodeIfPresent(String.self, forKey: .dominant_shade_label)
        shade_color_hex = try container.decodeIfPresent(String.self, forKey: .shade_color_hex)
        canopy_available = try container.decodeIfPresent(Bool.self, forKey: .canopy_available) ?? false
        shadow_available = try container.decodeIfPresent(Bool.self, forKey: .shadow_available) ?? false
    }
    
    init(
        distance_m: Float,
        duration_minutes: Int,
        shaded_percentage: Float,
        avg_comfort_score: Float,
        avg_shade_score: Float,
        avg_safety_score: Float,
        avg_noise_score: Float,
        avg_aqi_score: Float,
        avg_green_score: Float,
        grade: String,
        elevation_gain_ft: Int = 0,
        elevation_loss_ft: Int = 0,
        elevation_profile: [ComfortElevationPoint] = [],
        highlights: [String],
        warnings: [String],
        shade_timeline: [ShadeTimepoint],
        longest_unshaded_stretch_m: Float? = nil,
        microclimate_score: Float = 0,
        heat_delta_f: Float = 0,
        cool_corridor_percent: Float = 0,
        pollen_index: Int = 0,
        pollen_category: String = "Pollen unavailable",
        air_quality_label: String = "Air quality unavailable",
        air_quality_source: String = "pending",
        walk_score: Float = 0,
        best_departure_label: String? = nil,
        multimodal_summary: String? = nil,
        coverage_city: String? = nil,
        shade_data_tier: String = "unknown",
        shade_data_label: String = "Shade data unavailable",
        shade_certified: Bool = false,
        shade_segment_coloring_enabled: Bool = false,
        shade_confidence: Float = 0,
        safety_data_available: Bool = false,
        shade_summary_label: String? = nil,
        shade_summary_narrative: String? = nil,
        dominant_shade_type: String? = nil,
        dominant_shade_label: String? = nil,
        shade_color_hex: String? = nil,
        canopy_available: Bool = false,
        shadow_available: Bool = false
    ) {
        self.distance_m = distance_m
        self.duration_minutes = duration_minutes
        self.shaded_percentage = shaded_percentage
        self.avg_comfort_score = avg_comfort_score
        self.avg_shade_score = avg_shade_score
        self.avg_safety_score = avg_safety_score
        self.avg_noise_score = avg_noise_score
        self.avg_aqi_score = avg_aqi_score
        self.avg_green_score = avg_green_score
        self.grade = grade
        self.elevation_gain_ft = elevation_gain_ft
        self.elevation_loss_ft = elevation_loss_ft
        self.elevation_profile = elevation_profile
        self.highlights = highlights
        self.warnings = warnings
        self.shade_timeline = shade_timeline
        self.longest_unshaded_stretch_m = longest_unshaded_stretch_m
        self.microclimate_score = microclimate_score
        self.heat_delta_f = heat_delta_f
        self.cool_corridor_percent = cool_corridor_percent
        self.pollen_index = pollen_index
        self.pollen_category = pollen_category
        self.air_quality_label = air_quality_label
        self.air_quality_source = air_quality_source
        self.walk_score = walk_score
        self.best_departure_label = best_departure_label
        self.multimodal_summary = multimodal_summary
        self.coverage_city = coverage_city
        self.shade_data_tier = shade_data_tier
        self.shade_data_label = shade_data_label
        self.shade_certified = shade_certified
        self.shade_segment_coloring_enabled = shade_segment_coloring_enabled
        self.shade_confidence = shade_confidence
        self.safety_data_available = safety_data_available
        self.shade_summary_label = shade_summary_label
        self.shade_summary_narrative = shade_summary_narrative
        self.dominant_shade_type = dominant_shade_type
        self.dominant_shade_label = dominant_shade_label
        self.shade_color_hex = shade_color_hex
        self.canopy_available = canopy_available
        self.shadow_available = shadow_available
    }
}

// MARK: - ShadeTimepoint
struct ShadeTimepoint: Codable, Identifiable {
    let minute: Int
    let shade: Float
    let shadeType: String?
    let shadeLabel: String?
    let shadeColorHex: String?
    
    var id: String { "\(minute)-\(shadeType ?? "shade")-\(Int((shade * 1000).rounded()))" }

    enum CodingKeys: String, CodingKey {
        case minute, shade
        case shadeType = "shade_type"
        case shadeLabel = "shade_label"
        case shadeColorHex = "shade_color_hex"
    }

    init(
        minute: Int,
        shade: Float,
        shadeType: String? = nil,
        shadeLabel: String? = nil,
        shadeColorHex: String? = nil
    ) {
        self.minute = minute
        self.shade = shade
        self.shadeType = shadeType
        self.shadeLabel = shadeLabel
        self.shadeColorHex = shadeColorHex
    }
}

// MARK: - ComfortElevationPoint
struct ComfortElevationPoint: Codable, Identifiable {
    let pointIndex: Int
    let elevationFeet: Float
    let cumulativeGainFeet: Float
    let grade: Float

    var id: Int { pointIndex }
}

// MARK: - Sample Data
extension ComfortRoute {
    static let sample = ComfortRoute(
        route_id: "route_1",
        name: "Canopy Walk",
        geometry: GeoJSONGeometry(
            type: "LineString",
            coordinates: [
                [-84.3880, 33.7490],
                [-84.3860, 33.7510],
                [-84.3840, 33.7530]
            ]
        ),
        analytics: RouteAnalytics(
            distance_m: 1200,
            duration_minutes: 15,
            shaded_percentage: 72,
            avg_comfort_score: 0.78,
            avg_shade_score: 0.72,
            avg_safety_score: 0.85,
            avg_noise_score: 0.65,
            avg_aqi_score: 0.70,
            avg_green_score: 0.80,
            grade: "B",
            highlights: ["🌳 72% shaded", "🛡️ Safe route"],
            warnings: ["☀️ Full sun for 150m"],
            shade_timeline: [
                ShadeTimepoint(minute: 0, shade: 0.8),
                ShadeTimepoint(minute: 3, shade: 0.75),
                ShadeTimepoint(minute: 6, shade: 0.4),
                ShadeTimepoint(minute: 9, shade: 0.6),
                ShadeTimepoint(minute: 12, shade: 0.85),
                ShadeTimepoint(minute: 15, shade: 0.9)
            ],
            longest_unshaded_stretch_m: 150
        ),
        is_recommended: true,
        recommendation_reason: "Shadiest"
    )
    
    static let sampleRoutes: [ComfortRoute] = [
        sample,
        ComfortRoute(
            route_id: "route_2",
            name: "Direct Walk",
            geometry: GeoJSONGeometry(
                type: "LineString",
                coordinates: [
                    [-84.3880, 33.7490],
                    [-84.3850, 33.7500],
                    [-84.3840, 33.7530]
                ]
            ),
            analytics: RouteAnalytics(
                distance_m: 1050,
                duration_minutes: 13,
                shaded_percentage: 45,
                avg_comfort_score: 0.62,
                avg_shade_score: 0.45,
                avg_safety_score: 0.70,
                avg_noise_score: 0.55,
                avg_aqi_score: 0.60,
                avg_green_score: 0.50,
                grade: "C",
                highlights: ["⚡ Fastest route"],
                warnings: ["☀️ Low shade coverage", "🔊 Busy street"],
                shade_timeline: [
                    ShadeTimepoint(minute: 0, shade: 0.5),
                    ShadeTimepoint(minute: 3, shade: 0.4),
                    ShadeTimepoint(minute: 6, shade: 0.35),
                    ShadeTimepoint(minute: 9, shade: 0.5),
                    ShadeTimepoint(minute: 13, shade: 0.55)
                ],
                longest_unshaded_stretch_m: 280
            ),
            is_recommended: false,
            recommendation_reason: "Fastest"
        ),
        ComfortRoute(
            route_id: "route_3",
            name: "Canopy Walk",
            geometry: GeoJSONGeometry(
                type: "LineString",
                coordinates: [
                    [-84.3880, 33.7490],
                    [-84.3890, 33.7520],
                    [-84.3870, 33.7540],
                    [-84.3840, 33.7530]
                ]
            ),
            analytics: RouteAnalytics(
                distance_m: 1400,
                duration_minutes: 18,
                shaded_percentage: 85,
                avg_comfort_score: 0.88,
                avg_shade_score: 0.85,
                avg_safety_score: 0.90,
                avg_noise_score: 0.80,
                avg_aqi_score: 0.82,
                avg_green_score: 0.92,
                grade: "A",
                highlights: ["🌳 85% shaded", "🌿 Through park", "🛡️ Very safe"],
                warnings: [],
                shade_timeline: [
                    ShadeTimepoint(minute: 0, shade: 0.9),
                    ShadeTimepoint(minute: 4, shade: 0.88),
                    ShadeTimepoint(minute: 8, shade: 0.82),
                    ShadeTimepoint(minute: 12, shade: 0.85),
                    ShadeTimepoint(minute: 16, shade: 0.90),
                    ShadeTimepoint(minute: 18, shade: 0.92)
                ],
                longest_unshaded_stretch_m: 50
            ),
            is_recommended: false,
            recommendation_reason: "Greenest"
        )
    ]
}
