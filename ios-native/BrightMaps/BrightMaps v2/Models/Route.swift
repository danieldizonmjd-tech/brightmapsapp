import Foundation
import SwiftUI
import CoreLocation

// MARK: - TrafficLevel
enum TrafficLevel: String, Codable, Equatable {
    case light, moderate, heavy

    var color: Color {
        switch self {
        case .light:    return .safeGreen
        case .moderate: return .brightAmber
        case .heavy:    return .dangerRed
        }
    }

    var label: String {
        switch self {
        case .light:    return "Light traffic"
        case .moderate: return "Moderate traffic"
        case .heavy:    return "Heavy traffic"
        }
    }

    var fraction: CGFloat {
        switch self {
        case .light:    return 0.28
        case .moderate: return 0.60
        case .heavy:    return 0.90
        }
    }
}

// MARK: - TransitLine
struct TransitLine: Identifiable {
    var id = UUID()
    var name: String
    var color: Color
    var emoji: String
}

// MARK: - RouteType
enum RouteType: String, Codable, CaseIterable, Equatable {
    case greenest, fastest, shadiest

    // Walking names (preserved)
    var displayName: String {
        switch self {
        case .greenest:  return "Greenest"
        case .fastest:   return "Fastest"
        case .shadiest:  return "Most Shade"
        }
    }

    func modeDisplayName(for mode: TravelMode) -> String {
        switch mode {
        case .walking:
            return displayName
        case .bicycling:
            switch self {
            case .greenest:  return "Greenway"
            case .fastest:   return "Most Direct"
            case .shadiest:  return "Safest"
            }
        case .transit:
            switch self {
            case .greenest:  return "Fewest Transfers"
            case .fastest:   return "Fastest"
            case .shadiest:  return "Most Direct"
            }
        }
    }

    func modeAccentColor(for mode: TravelMode) -> Color {
        switch mode {
        case .walking:   return accentColor
        case .bicycling:
            switch self {
            case .greenest:  return .forestGreen
            case .fastest:   return .sageGreen
            case .shadiest:  return .safeGreen
            }
        case .transit:
            switch self {
            case .greenest:  return .forestGreen
            case .fastest:   return .sageGreen
            case .shadiest:  return .skyBlue
            }
    }
    }

    func modeSFSymbol(for mode: TravelMode) -> String {
        switch mode {
        case .walking:   return sfSymbol
        case .bicycling:
            switch self {
            case .greenest:  return "leaf.fill"
            case .fastest:   return "arrow.forward.circle.fill"
            case .shadiest:  return "shield.fill"
            }
        case .transit:
            switch self {
            case .greenest:  return "arrow.triangle.branch"
            case .fastest:   return "bolt.fill"
            case .shadiest:  return "arrow.right.circle.fill"
            }
        }
    }

    var accentColor: Color {
        switch self {
        case .greenest:  return .forestGreen
        case .fastest:   return .sageGreen
        case .shadiest:  return .skyBlue
        }
    }

    var timeDelta: String {
        switch self {
        case .greenest:  return "+5 min"
        case .fastest:   return "Fastest"
        case .shadiest:  return "+8 min"
        }
    }

    var sfSymbol: String {
        switch self {
        case .greenest:  return "leaf.fill"
        case .fastest:   return "bolt.fill"
        case .shadiest:  return "cloud.sun.fill"
        }
    }
}

// MARK: - RouteStepSegment
struct RouteStepSegment: Identifiable {
    var id = UUID()
    var coords: [CLLocationCoordinate2D]
    var hexColor: String?   // nil = use default route color
    var isDashed: Bool = false
    var stepType: String    // "walking", "transit", "bicycling", etc.
    var trafficRatio: Double = 1.0
}

// MARK: - Walking Comfort Core
enum ShadeType: String, Codable, Equatable, CaseIterable {
    case tree
    case building
    case combined
    case mixed
    case exposed
    case national   // NLCD national raster — tree canopy outside the 25 cities
    case night      // no sun above the horizon — shade is a non-factor
    case unknown    // no per-segment source data

    var color: Color {
        switch self {
        case .tree: return .shadeTree
        case .building: return .shadeBuilding
        case .combined, .mixed: return .shadeCombined
        case .exposed: return .shadeExposed
        case .national: return .shadeTree   // it IS tree canopy — same visual
        case .night: return .shadeNight
        case .unknown: return .shadeUnknown
        }
    }

    /// The color actually drawn on the live Google Maps route polyline (see
    /// BrightMapsMapView's shadeTypeUIColor, which now derives from this). Kept
    /// distinct from `color` above — badges/widgets use an amber building-shade
    /// tone, but the map itself has always used blue, and anything meant to look
    /// like "the route as it appears on the map" (e.g. the shareable route card)
    /// needs to match the map, not the badge palette.
    var mapPolylineColor: Color {
        switch self {
        case .tree, .national: return Color(hex: "#2D6A4F")
        case .building: return Color(hex: "#3E7DD4")
        case .combined, .mixed: return Color(hex: "#3A7E8A")
        case .night: return Color(hex: "#4A5578")
        case .exposed, .unknown: return Color(hex: "#E2483D")
        }
    }

    var label: String {
        switch self {
        case .tree: return "Tree shade"
        case .building: return "Building shade"
        case .combined, .mixed: return "Tree + building"
        case .exposed: return "Full sun"
        case .national: return "Tree canopy"
        case .night: return "Nighttime"
        case .unknown: return "No data"
        }
    }

    var icon: String {
        switch self {
        case .tree, .national: return "tree"
        case .building: return "building.2"
        case .combined, .mixed: return "tree"   // tree icon, color differentiates
        case .exposed: return "sun.max"
        case .night: return "moon.stars.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    /// Maps a server `shade_source` / `shade_type` string to a ShadeType.
    /// Never guesses — missing or unrecognised sources render as `.unknown`.
    static func from(_ source: String?) -> ShadeType {
        switch (source ?? "").lowercased() {
        case "tree", "canopy": return .tree
        case "building": return .building
        case "combined", "mixed": return .combined
        case "exposed", "sun", "none": return .exposed
        case "nlcd_national": return .national
        case "nlcd_canopy_precomputed": return .tree
        case "night": return .night
        default: return .unknown
        }
    }
}

struct RouteShadeSummary: Codable, Equatable {
    var shadePercentage: Int
    var shadeLabel: String
    var shadeNarrative: String
    var shadedDistanceMeters: Double
    var dominantShadeType: ShadeType
    var dominantShadeLabel: String
    var shadeColorHex: String
    var canopyAvailable: Bool
    var shadowAvailable: Bool
    var isDaylight: Bool

    var hasData: Bool {
        canopyAvailable || shadowAvailable || shadePercentage > 0
    }

    enum CodingKeys: String, CodingKey {
        case shadePercentage = "shade_percentage"
        case shadeLabel = "shade_label"
        case shadeNarrative = "shade_narrative"
        case shadedDistanceMeters = "shaded_distance_meters"
        case dominantShadeType = "dominant_shade_type"
        case dominantShadeLabel = "dominant_shade_label"
        case shadeColorHex = "shade_color_hex"
        case canopyAvailable = "canopy_available"
        case shadowAvailable = "shadow_available"
        case isDaylight = "is_daylight"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shadePercentage = try c.decode(Int.self, forKey: .shadePercentage)
        shadeLabel = try c.decode(String.self, forKey: .shadeLabel)
        shadeNarrative = try c.decode(String.self, forKey: .shadeNarrative)
        shadedDistanceMeters = try c.decode(Double.self, forKey: .shadedDistanceMeters)
        dominantShadeType = try c.decode(ShadeType.self, forKey: .dominantShadeType)
        dominantShadeLabel = try c.decode(String.self, forKey: .dominantShadeLabel)
        shadeColorHex = try c.decode(String.self, forKey: .shadeColorHex)
        canopyAvailable = try c.decode(Bool.self, forKey: .canopyAvailable)
        shadowAvailable = try c.decode(Bool.self, forKey: .shadowAvailable)
        isDaylight = try c.decodeIfPresent(Bool.self, forKey: .isDaylight) ?? true
    }

    init(
        shadePercentage: Int, shadeLabel: String, shadeNarrative: String,
        shadedDistanceMeters: Double, dominantShadeType: ShadeType, dominantShadeLabel: String,
        shadeColorHex: String, canopyAvailable: Bool, shadowAvailable: Bool, isDaylight: Bool = true
    ) {
        self.shadePercentage = shadePercentage
        self.shadeLabel = shadeLabel
        self.shadeNarrative = shadeNarrative
        self.shadedDistanceMeters = shadedDistanceMeters
        self.dominantShadeType = dominantShadeType
        self.dominantShadeLabel = dominantShadeLabel
        self.shadeColorHex = shadeColorHex
        self.canopyAvailable = canopyAvailable
        self.shadowAvailable = shadowAvailable
        self.isDaylight = isDaylight
    }
}

struct RouteShadeSegment: Identifiable {
    var id = UUID()
    var segmentID: String? = nil
    var segmentIndex: Int
    var shadePercent: Double
    var lastUpdated: Date
    var confidenceScore: Double
    var startPct: Double? = nil
    var endPct: Double? = nil
    var shadeType: String? = nil
    var shadeSource: String? = nil
    var shadeLabel: String? = nil
    var shadeColorHex: String? = nil
    var coordinates: [CLLocationCoordinate2D] = []
    var startCoord: CLLocationCoordinate2D? = nil
    var endCoord: CLLocationCoordinate2D? = nil
    var lengthMeters: Double? = nil
    var buildingShadePct: Double? = nil
    var canopyShadePct: Double? = nil

    /// shadeType is the backend's per-segment classification, already
    /// resolved from shade_pct + source (see _shade_type_for_percent) — it
    /// varies segment-to-segment. shadeSource is often a constant across an
    /// entire route (e.g. every NLCD segment carries shade_source
    /// "nlcd_national" regardless of whether that particular segment is
    /// tree-shaded or exposed), so preferring it here was collapsing every
    /// NLCD segment to the same .national (green) color and erasing the
    /// real tree-vs-exposed distinction the backend already computed.
    var effectiveShadeSource: String? {
        shadeType ?? shadeSource
    }
}

// MARK: - Pedestrian Quality Score (PQS) — traffic stress
/// Server-computed "traffic stress" quality for a route, entirely pre-formatted —
/// iOS renders `label`/`detail`/`confidence` and per-segment `tier` only, never a
/// raw score (see CLAUDE.md §3.1). Tiers run 1 (calm) through 4 (hostile).
struct RoutePathQuality: Codable, Equatable {
    var score: Int?
    var label: String
    var detail: String
    var stressSegments: [StressSegment]
    var confidence: String

    struct StressSegment: Codable, Equatable {
        var startPct: Double
        var endPct: Double
        var tier: Int

        enum CodingKeys: String, CodingKey {
            case tier
            case startPct = "start_pct"
            case endPct = "end_pct"
        }
    }

    enum CodingKeys: String, CodingKey {
        case score, label, detail, confidence
        case stressSegments = "stress_segments"
    }
}

struct ElevationProfilePoint: Identifiable {
    var id = UUID()
    var pointIndex: Int
    var elevationMeters: Double
    var cumulativeGainMeters: Double
    var grade: Double
}

struct ComfortScore: Equatable {
    var baseScore: Double = 0
    var shadeComponent: Double = 0
    var elevationComponent: Double = 0
    var weatherComponent: Double = 0
    var timeOfDayComponent: Double = 0
    var personalizedComponent: Double = 0

    var total: Double {
        min(100, max(0, baseScore + shadeComponent + elevationComponent + weatherComponent + timeOfDayComponent + personalizedComponent))
    }

    static let placeholder = ComfortScore(baseScore: 50)
}

struct RoutePreferences: Equatable {
    /// -1 avoids shade, 0 balances, +1 seeks shade.
    var shadePreference: Double = 0.6
    /// 0 is hill-averse, 1 accepts steep routes.
    var elevationTolerance: Double = 0.45
    var weatherSensitivity: Double = 0.55
    var timeOfDay: Date = Date()
    var accessibilityNeeds: [String] = []
}

// MARK: - Route
enum RouteEnrichmentState: String {
    case pending
    case enriching
    case complete
}

struct RouteLayerScore: Identifiable, Codable, Equatable {
    var id: String { layer }
    let layer: String
    let label: String
    let score: Int
    let weight: Double
    let contributionLabel: String

    enum CodingKeys: String, CodingKey {
        case layer, label, score, weight
        case contributionLabel = "contribution_label"
    }
}

struct Route: Identifiable {
    var id: UUID
    var type: RouteType
    var polylineCoords: [CLLocationCoordinate2D]
    var durationMinutes: Int
    var distanceMiles: Double
    var shadeScore: Double    // 0–100
    var aqiScore: Double      // 0–100 (lower = cleaner)
    var noiseScore: Double    // 0–100 (lower = quieter)
    var greenScore: Double    // 0–100 (higher = greener)
    var safetyScore: Double   // 0–100 (higher = safer)
    var safetyDataAvailable: Bool = false
    var isRecommended: Bool
    var name: String? = nil

    // Walking / Driving
    var mainStreets: [String] = []
    var viaNames: [String] = []

    // Cycling
    var elevationGainFt: Int = 0
    var elevationLossFt: Int = 0

    // Transit
    var transitLines: [TransitLine] = []
    var transitPlannedArrivalDate: Date? = nil

    // Driving
    var trafficLevel: TrafficLevel = .light
    var hasTolls: Bool = false
    var tollCost: String? = nil

    // Parsed navigation steps
    var steps: [RouteStep] = []

    // Per-step segments with color metadata
    var stepSegments: [RouteStepSegment] = []

    // Walking-first intelligence carried with the route, not loose UI state.
    var shadeSegments: [RouteShadeSegment] = []
    var shadeSummary: RouteShadeSummary? = nil

    // Three-tier fused shade metadata (backend shade promotion).
    var shadeTier: String? = nil               // "full_fusion" | "nlcd_national" | "canopy_fallback" | "none"
    var shadeSourceTop: String? = nil          // top-level shade_source from the route response
    var buildingShadowsIncluded: Bool = false
    var shadeDataYear: String? = nil           // "2023"
    var shadeProseSummary: String? = nil
    var treeShadePct: Double? = nil
    var buildingShadePct: Double? = nil
    var combinedShadePct: Double? = nil
    var exposedPct: Double? = nil
    var elevationProfile: [ElevationProfilePoint] = []
    var comfortScore: ComfortScore = .placeholder
    var preferences: RoutePreferences = RoutePreferences()
    var analysisStartTime: Date = Date()
    var analysisUpdatedAt: Date = Date()
    var microclimateScore: Double = 0
    var heatDeltaF: Double = 0
    var coolCorridorPercent: Double = 0
    var pollenIndex: Int = 0
    var pollenCategory: String = "Pollen unavailable"
    var airQualityLabel: String = "Air quality unavailable"
    var airQualitySource: String = "pending"
    var walkScore: Double = 0
    var bestDepartureLabel: String? = nil
    var multimodalSummary: String? = nil
    var coverageCity: String? = nil
    var shadeDataTier: String = "unknown"
    var shadeDataLabel: String = "Shade data unavailable"
    var shadeCertified: Bool = false
    var shadeSegmentColoringEnabled: Bool = false
    var shadeConfidence: Double = 0
    var bikeInfraCoveragePercent: Double = 0
    var protectedBikeCoveragePercent: Double = 0
    var carFreeBikeCoveragePercent: Double = 0
    var classifications: [RouteClassification] = []
    var adaAccessible: Bool = false
    var adaDataComplete: Bool = false
    var classificationDegraded: Bool = false

    /// Backend routing engine that produced this route. `"comfort_v2"` = the
    /// pedestrian-graph router (ATL + PGH). Nil/empty = Google or OSRM fallback.
    var engine: String? = nil

    /// Backend route identifier used to poll asynchronously computed enrichment.
    /// Nil for routes that did not come from the BrightMaps backend.
    var backendRouteID: String? = nil
    var enrichmentState: RouteEnrichmentState = .complete
    var routeComfortScore: Int? = nil
    var routeComfortLabel: String? = nil
    var routeComfortNudge: String? = nil
    var layerBreakdown: [RouteLayerScore] = []

    /// Traffic-stress (PQS) quality for this route. Optional end-to-end so
    /// older backend responses without the field still decode fine. Free
    /// tier — no FeatureGate check gates this (see CLAUDE.md §8).
    var pathQuality: RoutePathQuality? = nil
}

extension Route: Equatable {
    static func == (lhs: Route, rhs: Route) -> Bool { lhs.id == rhs.id }
}

enum ShadeApprovedRegion {
    private static let boxes: [(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [
        (33.4, 34.2, -84.9, -84.0),          // Atlanta
        (33.0, 33.9, -112.8, -111.5),        // Phoenix
        (25.4, 26.3, -80.7, -80.0),          // Miami
        (29.4, 30.2, -95.9, -94.9),          // Houston
        (32.4, 33.3, -97.5, -96.4),          // Dallas
        (40.4, 41.1, -74.5, -73.6),          // New York City
        (41.5, 42.3, -88.3, -87.5),          // Chicago
        (33.7, 34.4, -118.7, -117.6),        // Los Angeles
        (37.4, 38.0, -122.6, -121.7),        // San Francisco
        (38.7, 39.2, -77.5, -76.8),          // Washington DC
        (42.1, 42.6, -71.5, -70.8),          // Boston
        (47.3, 47.8, -122.5, -121.9),        // Seattle
        (30.0, 30.7, -98.1, -97.4),          // Austin
        (39.5, 40.0, -105.3, -104.6),        // Denver
        (35.9, 36.4, -87.1, -86.4),          // Nashville
        (45.3, 45.7, -123.0, -122.3),        // Portland
        (32.5, 33.1, -117.4, -116.8),        // San Diego
        (39.8, 40.2, -75.5, -74.9),          // Philadelphia
        (29.8, 30.2, -90.4, -89.6),          // New Orleans
        (27.7, 28.2, -82.8, -82.1),          // Tampa
        (35.0, 35.5, -81.2, -80.5),          // Charlotte
        (33.3, 33.7, -87.1, -86.5),          // Birmingham
        (31.9, 32.2, -81.4, -80.9),          // Savannah
        (32.6, 33.0, -80.3, -79.8),          // Charleston
        (40.4, 40.9, -112.2, -111.6)         // Salt Lake City
    ]

    static func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        boxes.contains { box in
            box.minLat <= coordinate.latitude &&
                coordinate.latitude <= box.maxLat &&
                box.minLon <= coordinate.longitude &&
                coordinate.longitude <= box.maxLon
        }
    }

    static func containsAny(_ coordinates: [CLLocationCoordinate2D]) -> Bool {
        coordinates.contains { coordinate in
            boxes.contains { box in
                box.minLat <= coordinate.latitude &&
                    coordinate.latitude <= box.maxLat &&
                    box.minLon <= coordinate.longitude &&
                    coordinate.longitude <= box.maxLon
            }
        }
    }
}

extension Route {
    var isInShadeApprovedRegion: Bool {
        ShadeApprovedRegion.containsAny(polylineCoords)
    }

    var shouldShowShadeFeatures: Bool {
        // A total backend fallback (e.g. every shade query timed out) still
        // attaches a resolvable-looking tier string like "nlcd_national" or
        // "canopy_fallback" — those aren't in unavailableTiers below, so the
        // tier heuristic alone can't tell "real nationwide data" apart from
        // "we have nothing and this is just the tier default." shadeSummary's
        // own canopy/shadow-available flags are the actual signal for that;
        // trust them first when present.
        if let summary = shadeSummary, !summary.hasData {
            return false
        }

        // Trust the backend's actual coverage rather than a hardcoded client
        // region list. Shade is available for the whole contiguous US via the
        // 3-tier engine (city fusion / NLCD national / precomputed canopy), so
        // show it whenever the backend returned usable shade for this route.
        let tier = shadeDataTier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let shadeTierValue = (shadeTier ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unavailableTiers: Set<String> = [
            "unsupported", "unavailable", "outside_coverage", "outside coverage", "none", "",
        ]
        if unavailableTiers.contains(shadeTierValue) && unavailableTiers.contains(tier) && shadeSegments.isEmpty {
            return false
        }
        // Real shade present: segments, a resolved tier, or a non-trivial score.
        return !shadeSegments.isEmpty
            || !unavailableTiers.contains(shadeTierValue)
            || !unavailableTiers.contains(tier)
            || shadeScore > 0
    }
}

extension Route {
    var prominentViaNames: [String] {
        let source = viaNames.isEmpty ? mainStreets : viaNames
        return Array(source
            .map { Self.cleanRouteDisplayText($0) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, name in
                if !result.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                    result.append(name)
                }
            }
            .prefix(2))
    }

    func displayName(for mode: TravelMode, allowShadeFeatures: Bool = true) -> String {
        if let rawName = name,
           let cleanName = Optional(Self.cleanRouteDisplayText(rawName)),
           !cleanName.isEmpty,
           !Self.isGenericRouteName(cleanName) {
            if !allowShadeFeatures,
               cleanName.localizedCaseInsensitiveContains("shade") || cleanName.localizedCaseInsensitiveContains("canopy") {
                return type == .fastest ? "Direct Walk" : "Comfort Walk"
            }
            return cleanName
        }

        switch mode {
        case .walking:
            switch type {
            case .fastest: return "Direct Walk"
            case .greenest: return "Green Walk"
            case .shadiest: return allowShadeFeatures ? "Shade Route" : "Comfort Walk"
            }
        case .bicycling:
            if bestDepartureLabel?.localizedCaseInsensitiveContains("car-free") == true {
                return "Car-free Trail"
            }
            switch type {
            case .fastest: return "Direct Ride"
            case .greenest: return "Greenway Ride"
            case .shadiest: return "Calm Streets"
            }
        case .transit:
            switch type {
            case .fastest: return "Fastest Transit"
            case .greenest: return "Fewest Transfers"
            case .shadiest: return "Direct Transit"
            }
        }
    }

    private static let genericRouteNames: Set<String> = [
        "alternate",
        "alternate path",
        "alternative",
        "alternative path",
        "alt",
        "route",
        "comfort",
        "path",
        "recommended",
        "brightmaps pick"
    ]

    static func isGenericRouteName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return true }
        if genericRouteNames.contains(lower) { return true }
        if lower.hasPrefix("alternate ") || lower.hasPrefix("alternative ") { return true }
        if lower.range(of: #"^alt(ernate|ernative)?\s*#?\d+$"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func cleanRouteDisplayText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let warningPatterns = [
            #"(?i)\bexposed\s+stretch\s+ahead\b"#,
            #"(?i)\blimited\s+shade\s+(on\s+this\s+route|ahead)?\b"#,
            #"(?i)\blow\s+shade\s+coverage\b"#,
            #"(?i)(?:[·•|,—\-:]\s*)?\b(?:about\s+)?\d+\s*(?:min(?:ute)?s?)\s+(?:of\s+)?(?:direct\s+)?sun(?:light|\s+exposure)?\b[^·•|,;]*"#,
            #"(?i)(?:[·•|,—\-:]\s*)?\b(?:mostly|partly|fully)?\s*(?:shaded|unshaded|exposed)\s+(?:stretch|section|route)?\b[^·•|,;]*"#
        ]
        for pattern in warningPatterns {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        text = text
            .replacingOccurrences(of: #"(?i)\bvia\s*[·•\-:,\s]*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^[·•\-:,\s]+|[·•\-:,\s]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }
}

// MARK: - Sample Routes
extension Route {
    static let sampleRoutes: [Route] = [
        Route(
            id: UUID(),
            type: .greenest,
            polylineCoords: [
                CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769),
                CLLocationCoordinate2D(latitude: 33.7530, longitude: -84.3760),
                CLLocationCoordinate2D(latitude: 33.7560, longitude: -84.3700),
                CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607)
            ],
            durationMinutes: 24,
            distanceMiles: 1.4,
            shadeScore: 64,
            aqiScore: 38,
            noiseScore: 22,
            greenScore: 82,
            safetyScore: 78,
            isRecommended: true,
            mainStreets: ["Peachtree St NE", "W Ponce de Leon Ave"],
            elevationGainFt: 38,
            transitLines: [
                TransitLine(name: "MARTA Gold", color: .brightAmber, emoji: "🟡"),
                TransitLine(name: "MARTA Red",  color: .dangerRed,   emoji: "🔴")
            ],
            trafficLevel: .light,
            hasTolls: false
        ),
        Route(
            id: UUID(),
            type: .fastest,
            polylineCoords: [
                CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769),
                CLLocationCoordinate2D(latitude: 33.7510, longitude: -84.3700),
                CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607)
            ],
            durationMinutes: 19,
            distanceMiles: 1.1,
            shadeScore: 31,
            aqiScore: 55,
            noiseScore: 61,
            greenScore: 40,
            safetyScore: 65,
            isRecommended: false,
            mainStreets: ["Spring St NW", "Ivan Allen Jr Blvd"],
            elevationGainFt: 12,
            transitLines: [
                TransitLine(name: "MARTA Red", color: .dangerRed, emoji: "🔴")
            ],
            trafficLevel: .moderate,
            hasTolls: false
        ),
        Route(
            id: UUID(),
            type: .shadiest,
            polylineCoords: [
                CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769),
                CLLocationCoordinate2D(latitude: 33.7540, longitude: -84.3750),
                CLLocationCoordinate2D(latitude: 33.7580, longitude: -84.3680),
                CLLocationCoordinate2D(latitude: 33.7555, longitude: -84.3620),
                CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607)
            ],
            durationMinutes: 27,
            distanceMiles: 1.5,
            shadeScore: 82,
            aqiScore: 41,
            noiseScore: 28,
            greenScore: 75,
            safetyScore: 82,
            isRecommended: false,
            mainStreets: ["Piedmont Ave NE", "Ralph McGill Blvd NE", "Boulevard NE"],
            elevationGainFt: 55,
            transitLines: [
                TransitLine(name: "MARTA Blue",  color: .skyBlue,   emoji: "🔵"),
                TransitLine(name: "MARTA Green", color: .safeGreen, emoji: "🟢")
            ],
            trafficLevel: .heavy,
            hasTolls: true,
            tollCost: "~$2.50"
        )
    ]
}

// MARK: - ComfortRoute Conversion
extension Route {
    /// Converts this Route into a ComfortRoute for display in RouteComparisonCard.
    func toComfortRoute(uvIndex: Double = 0, includeShade: Bool = true) -> ComfortRoute {
        // Generate highlights from scores
        var highlights: [String] = []
        var warnings: [String] = []

        let summaryHasShadeData = shadeSummary?.hasData == true
        let calculatedShadeScore = max(0, min(100, Double(shadeSummary?.shadePercentage ?? Int(shadeScore.rounded()))))
        let hasShadeData = includeShade && shouldShowShadeFeatures && (summaryHasShadeData || calculatedShadeScore > 0 || !shadeSegments.isEmpty)
        let displayShadeLabel = summaryHasShadeData ? (shadeSummary?.shadeLabel ?? "\(Int(calculatedShadeScore.rounded()))% shaded") : shadeDataLabel
        let displayShadeNarrative = shadeSummary?.shadeNarrative.trimmingCharacters(in: .whitespacesAndNewlines)
        let comfortShadeInput = hasShadeData ? calculatedShadeScore : 50
        let comfortSafetyInput = safetyDataAvailable ? safetyScore : 50
        let hasGoogleAQI = airQualitySource == "google_air_quality"
        let comfortInputs = [comfortShadeInput, comfortSafetyInput, greenScore, 100 - noiseScore]
        let baseComfortInput = comfortInputs.reduce(0, +) / Double(comfortInputs.count)
        let cleanAirInput = hasGoogleAQI ? (100 - aqiScore) : 0
        if hasShadeData { highlights.append(displayShadeLabel) }
        if let displayShadeNarrative, !displayShadeNarrative.isEmpty, hasShadeData {
            highlights.append(displayShadeNarrative)
        }
        if shadeCertified && shouldShowShadeFeatures && !summaryHasShadeData,
           !shadeDataLabel.localizedCaseInsensitiveContains("unavailable") {
            highlights.append("\(shadeDataLabel) • \(Int((shadeConfidence * 100).rounded()))% confidence")
        } else if !hasShadeData {
            if shouldShowShadeFeatures,
               !shadeDataLabel.localizedCaseInsensitiveContains("unavailable"),
               !shadeDataLabel.localizedCaseInsensitiveContains("loading") {
                warnings.append(shadeDataLabel)
            }
        }
        if elevationGainFt <= 20 { highlights.append("Minimal elevation gain") }
        else { highlights.append("+\(elevationGainFt) ft elevation gain") }
        let fallbackWalkScore = hasGoogleAQI
            ? (baseComfortInput * 4 + cleanAirInput) / 5
            : baseComfortInput
        let displayWalkScore = walkScore > 0 ? walkScore : (comfortScore == .placeholder ? fallbackWalkScore : comfortScore.total)
        let displayMicroclimate = microclimateScore > 0 ? microclimateScore : max(0, min(100, 100 - max(0, heatDeltaF) * 6))
        if coolCorridorPercent >= 60 { highlights.append("\(Int(coolCorridorPercent.rounded()))% cool corridor") }
        if safetyDataAvailable && safetyScore >= 70 { highlights.append("Safe corridor") }
        if greenScore >= 60 { highlights.append("High tree canopy") }
        if hasGoogleAQI && aqiScore <= 40 { highlights.append("Google AQI: clean air") }

        if elevationGainFt >= 120 { warnings.append("Noticeable climb: +\(elevationGainFt) ft") }
        // "+N°F hotter blocks" warning disabled pre-launch — unclear to users
        // without more context and was surfacing on most cards.
        if noiseScore >= 70 { warnings.append("Noisy corridor") }
        if hasGoogleAQI && aqiScore >= 75 { warnings.append("Google AQI: poor air quality") }
        if safetyDataAvailable && safetyScore < 40 { warnings.append("Low-safety area") }

        // UV-aware sunscreen warnings
        let uvAdvisory = UVAdvisory(uvIndex: uvIndex, shadeScore: calculatedShadeScore)
        switch uvAdvisory.level {
        case .moderate:
            warnings.append("UV \(Int(uvIndex)) — consider SPF")
        case .high:
            warnings.append("High UV \(Int(uvIndex)) — SPF recommended")
        case .veryHigh:
            warnings.append("Very high UV — SPF 50+ required")
        case .extreme:
            warnings.append("Extreme UV \(Int(uvIndex)) — cover up + SPF 50+")
        case .low:
            break
        }

        let comfort = comfortScore == .placeholder
            ? Float(fallbackWalkScore) / 100
            : Float(comfortScore.total / 100.0)
        let timeline = !hasShadeData ? [] : shadeSegments.enumerated().map { offset, segment in
            ShadeTimepoint(
                minute: max(0, Int((Double(durationMinutes) * Double(offset)) / Double(max(1, shadeSegments.count - 1)))),
                shade: Float(segment.shadePercent / 100.0),
                shadeType: segment.shadeType,
                shadeLabel: segment.shadeLabel,
                shadeColorHex: segment.shadeColorHex
            )
        }
        let comfortElevationProfile = elevationProfile.enumerated().map { offset, point in
            ComfortElevationPoint(
                pointIndex: offset,
                elevationFeet: Float(point.elevationMeters * 3.28084),
                cumulativeGainFeet: Float(point.cumulativeGainMeters * 3.28084),
                grade: Float(point.grade)
            )
        }
        let displayElevationLossFt = elevationLossFt > 0
            ? elevationLossFt
            : Self.elevationLossFeet(from: elevationProfile)

        let analytics = RouteAnalytics(
            distance_m: Float(distanceMiles * 1609.34),
            duration_minutes: durationMinutes,
            shaded_percentage: Float(hasShadeData ? calculatedShadeScore : 0),
            avg_comfort_score: comfort,
            avg_shade_score: hasShadeData ? Float(calculatedShadeScore) / 100 : 0,
            avg_safety_score: safetyDataAvailable ? Float(safetyScore) / 100 : 0,
            avg_noise_score: Float(100 - noiseScore) / 100,  // invert: higher = quieter = better
            avg_aqi_score: hasGoogleAQI ? Float(cleanAirInput) / 100 : 0,
            avg_green_score: Float(greenScore) / 100,
            grade: comfortGrade,
            elevation_gain_ft: elevationGainFt,
            elevation_loss_ft: displayElevationLossFt,
            elevation_profile: comfortElevationProfile,
            highlights: highlights,
            warnings: warnings,
            shade_timeline: timeline,
            longest_unshaded_stretch_m: nil,
            microclimate_score: Float(displayMicroclimate),
            heat_delta_f: Float(heatDeltaF),
            cool_corridor_percent: Float(coolCorridorPercent),
            pollen_index: pollenIndex,
            pollen_category: pollenCategory,
            air_quality_label: airQualityLabel,
            air_quality_source: airQualitySource,
            walk_score: Float(displayWalkScore),
            best_departure_label: bestDepartureLabel,
            multimodal_summary: multimodalSummary,
            coverage_city: coverageCity,
            shade_data_tier: shadeDataTier,
            shade_data_label: displayShadeLabel,
            shade_certified: shadeCertified,
            shade_segment_coloring_enabled: shadeSegmentColoringEnabled,
            shade_confidence: Float(shadeConfidence),
            safety_data_available: safetyDataAvailable,
            shade_summary_label: shadeSummary?.shadeLabel,
            shade_summary_narrative: shadeSummary?.shadeNarrative,
            dominant_shade_type: shadeSummary?.dominantShadeType.rawValue,
            dominant_shade_label: shadeSummary?.dominantShadeLabel,
            shade_color_hex: shadeSummary?.shadeColorHex,
            canopy_available: shadeSummary?.canopyAvailable ?? false,
            shadow_available: shadeSummary?.shadowAvailable ?? false
        )

        let coords = polylineCoords.map { [$0.longitude, $0.latitude] }
        let geometry = GeoJSONGeometry(type: "LineString", coordinates: coords)

        return ComfortRoute(
            route_id: id.uuidString,
            name: name,
            geometry: geometry,
            analytics: analytics,
            is_recommended: isRecommended,
            recommendation_reason: isRecommended ? type.displayName : nil
        )
    }

    /// A–F grade based on composite comfort score
    private var comfortGrade: String {
        let safetyInput = safetyDataAvailable ? safetyScore : 50
        let composite = comfortScore == .placeholder
            ? (shadeScore + safetyInput + greenScore + (100 - noiseScore) + (100 - aqiScore)) / 5
            : comfortScore.total
        switch composite {
        case 85...: return "A"
        case 75..<85: return "B"
        case 60..<75: return "C"
        case 45..<60: return "D"
        default: return "F"
        }
    }

    private static func elevationLossFeet(from profile: [ElevationProfilePoint]) -> Int {
        guard profile.count >= 2 else { return 0 }
        var lossMeters = 0.0
        var previous = profile[0].elevationMeters
        for point in profile.dropFirst() {
            lossMeters += max(0.0, previous - point.elevationMeters)
            previous = point.elevationMeters
        }
        return Int((lossMeters * 3.28084).rounded())
    }
}

// MARK: - Composite shade display helpers
// Pure display mappings of server-sent data — no shade computation happens here.
extension Route {
    /// Fraction of the route covered by each shade type, derived from the
    /// server's per-segment breakdown. Returns nil when no segments exist.
    var shadeBreakdown: (tree: Double, building: Double, combined: Double, exposed: Double)? {
        if treeShadePct != nil || buildingShadePct != nil || combinedShadePct != nil || exposedPct != nil {
            let tree = max(0, treeShadePct ?? 0)
            let building = max(0, buildingShadePct ?? 0)
            let combined = max(0, combinedShadePct ?? 0)
            let exposed = exposedPct ?? max(0, 100 - tree - building - combined)
            return (
                tree: min(100, tree),
                building: min(100, building),
                combined: min(100, combined),
                exposed: min(100, max(0, exposed))
            )
        }

        guard !shadeSegments.isEmpty else { return nil }
        var totals: [ShadeType: Double] = [:]
        var totalWeight = 0.0
        for segment in shadeSegments {
            let weight: Double
            if let length = segment.lengthMeters, length > 0 {
                weight = length
            } else if let start = segment.startPct, let end = segment.endPct, end > start {
                weight = end - start
            } else {
                weight = 1.0 / Double(shadeSegments.count)
            }
            totals[ShadeType.from(segment.effectiveShadeSource), default: 0] += weight
            totalWeight += weight
        }
        guard totalWeight > 0 else { return nil }
        func pct(_ types: [ShadeType]) -> Double {
            types.reduce(0) { $0 + (totals[$1] ?? 0) } / totalWeight * 100.0
        }
        return (
            tree: pct([.tree, .national]),
            building: pct([.building]),
            combined: pct([.combined, .mixed]),
            exposed: pct([.exposed, .unknown])
        )
    }

    /// Shade types actually present in this route's segments, for legends.
    var presentShadeTypes: [ShadeType] {
        var seen: [ShadeType] = []
        for segment in shadeSegments {
            let type = ShadeType.from(segment.effectiveShadeSource)
            if !seen.contains(type) { seen.append(type) }
        }
        return seen
    }

    /// 2–3 word shade character label derived from server percentages.
    var shadeCharacterLabel: (text: String, color: Color)? {
        guard let tier = shadeTier, tier != "none", let breakdown = shadeBreakdown else { return nil }
        let totalShaded = breakdown.tree + breakdown.building + breakdown.combined

        if tier == "nlcd_national" {
            if totalShaded >= 70 { return ("Well shaded", .shadeTree) }
            if totalShaded >= 40 { return ("Partial shade", .textSecondary) }
            return ("Mostly exposed", .textSecondary)
        }

        let treeTotal = breakdown.tree + breakdown.combined * 0.5
        let buildingTotal = breakdown.building + breakdown.combined * 0.5

        if totalShaded >= 80 {
            if treeTotal > buildingTotal * 2 { return ("Deep tree cover", .shadeTree) }
            if buildingTotal > treeTotal * 2 { return ("Urban canyon", .shadeBuilding) }
            return ("Heavy mixed shade", .shadeCombined)
        }
        if totalShaded >= 60 {
            if treeTotal > buildingTotal * 1.5 { return ("Mostly tree shade", .shadeTree) }
            if buildingTotal > treeTotal * 1.5 { return ("Mostly building shade", .shadeBuilding) }
            return ("Mixed shade", .shadeCombined)
        }
        if totalShaded >= 35 { return ("Partial shade", .textSecondary) }
        return ("Mostly exposed", .textSecondary)
    }

    /// Honest data-source disclosure line, ALL CAPS, shown under shade surfaces.
    var shadeTierDisclosure: String? {
        let year = shadeDataYear ?? "2023"
        switch shadeTier {
        case "full_fusion": return "TREE CANOPY + BUILDING SHADOWS · \(year)"
        case "nlcd_national": return "TREE CANOPY DATA · NATIONWIDE COVERAGE · \(year)"
        case "canopy_fallback": return "SHADE ESTIMATE · AREA AVERAGE"
        case "none": return "SHADE DATA UNAVAILABLE FOR THIS AREA"
        default: return nil
        }
    }

    /// The breakdown card only appears for full-fusion routes with building shadows.
    var showsCompositeShadeBreakdown: Bool {
        shadeTier == "full_fusion" && buildingShadowsIncluded && shadeBreakdown != nil
    }
}
