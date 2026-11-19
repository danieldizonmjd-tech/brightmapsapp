// Requires Google Maps iOS SDK via CocoaPods — see Podfile
import Foundation
import SwiftUI
import CoreLocation
import Combine

// MARK: - Camera Position (SDK-independent)
struct CameraPosition: Equatable {
    var latitude: Double
    var longitude: Double
    var zoom: Float
    var bearing: Double
    var viewingAngle: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static let atlanta = CameraPosition(
        latitude: 33.7490, longitude: -84.3880,
        zoom: 14, bearing: 0, viewingAngle: 0
    )
}

// MARK: - Screen State
enum ScreenState: Equatable {
    case home, search, routePreview, activeNavigation, placeDetail, settings, onboarding
}

// MARK: - Active Sheet
enum ActiveSheet: Identifiable {
    case settings, placeDetail, arrival
    var id: Self { self }
}

// MARK: - Travel Mode
enum TravelMode: String, CaseIterable, Identifiable {
    case walking   = "walking"
    case bicycling = "bicycling"
    case transit   = "transit"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .walking:   return "Walk"
        case .bicycling: return "Bike"
        case .transit:   return "Transit"
        }
    }

    var icon: String {
        switch self {
        case .walking:   return "figure.walk"
        case .bicycling: return "bicycle"
        case .transit:   return "tram.fill"
        }
    }

    var googleMode: String {
        switch self {
        case .walking:   return "walking"
        case .bicycling: return "bicycling"
        case .transit:   return "transit"
        }
    }

    var liveNavMode: String {
        switch self {
        case .walking:   return "walk"
        case .bicycling: return "cycle"
        case .transit:   return "transit"
        }
    }

    var travelLabel: String {
        switch self {
        case .walking:   return "walk"
        case .bicycling: return "bike"
        case .transit:   return "transit"
        }
    }
}

// MARK: - Bike Assist Mode
enum BikeAssistMode: String, CaseIterable, Identifiable {
    case pedal
    case electric
    case scooter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pedal: return "Pedal"
        case .electric: return "E-bike"
        case .scooter: return "E-scooter"
        }
    }

    var icon: String {
        switch self {
        case .pedal: return "bicycle"
        case .electric: return "bolt.fill"
        case .scooter: return "scooter"
        }
    }

    var cruisingMPH: Double {
        switch self {
        case .pedal: return 11.5
        case .electric: return 17.0
        case .scooter: return 13.0
        }
    }
}

// MARK: - Map View Mode
enum MapViewMode: String, CaseIterable {
    case standard  = "standard"
    case satellite = "satellite"
    case terrain   = "terrain"
}

// MARK: - BrightMaps Mode
enum MapMode: String, CaseIterable, Identifiable, Equatable {
    case navigate
    case explore

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .navigate: return "Navigate"
        case .explore: return "Explore"
        }
    }
}

enum ExploreMode: String, CaseIterable, Identifiable, Equatable {
    case comfortCorridors = "comfort_corridors"
    case trails
    case roundTrip = "round_trip"
    case wander

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .comfortCorridors: return "Comfort"
        case .trails: return "Trails"
        case .roundTrip: return "Loop"
        case .wander: return "Wander"
        }
    }

    var icon: String {
        switch self {
        case .comfortCorridors: return "leaf.fill"
        case .trails: return "figure.walk"
        case .roundTrip: return "arrow.triangle.turn.up.right.circle.fill"
        case .wander: return "sparkles"
        }
    }
}

enum ComfortPreference: String, CaseIterable, Identifiable, Equatable {
    case shade
    case quiet
    case green
    case balanced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shade: return "Shade"
        case .quiet: return "Quiet"
        case .green: return "Green"
        case .balanced: return "Balanced"
        }
    }
}

// MARK: - FitBoundsRequest
struct FitBoundsRequest: Equatable {
    var nonce: UUID = UUID()
    var coordinates: [CLLocationCoordinate2D]
    var paddingPts: CGFloat

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.nonce == rhs.nonce }
}

// MARK: - V1 GeoJSON Layer Data
enum MapLayerGeometry: Equatable {
    case point(CLLocationCoordinate2D)
    case lineString([CLLocationCoordinate2D])
    case polygon([[CLLocationCoordinate2D]])
    case multiLineString([[CLLocationCoordinate2D]])
    case multiPolygon([[[CLLocationCoordinate2D]]])
}

struct MapLayerFeature: Identifiable, Equatable {
    var id: String
    var geometry: MapLayerGeometry
    var properties: [String: String]

    var colorHex: String? {
        properties["color_hex"] ?? properties["classification_color_hex"]
    }
}

struct MapLayerData: Equatable {
    var layerType: MapLayerType
    var features: [MapLayerFeature]
    var nonce: UUID = UUID()

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.nonce == rhs.nonce }
}

struct TripCompletionStats: Decodable, Equatable {
    let distanceMeters: Double
    let durationMinutes: Int
    let shadePercent: Double
    let treeShadePercent: Double
    let buildingShadePercent: Double
    let comfortScore: Double
    let sunAvoidedMinutes: Int
    let dominantShadeType: String?

    enum CodingKeys: String, CodingKey {
        case distanceMeters = "distance_m"
        case durationMinutes = "duration_min"
        case shadePercent = "shade_pct"
        case treeShadePercent = "tree_shade_pct"
        case buildingShadePercent = "building_shade_pct"
        case comfortScore = "comfort_score"
        case sunAvoidedMinutes = "sun_avoided_min"
        case dominantShadeType = "dominant_shade_type"
    }
}

struct TripShareableCard: Decodable, Equatable {
    let headline: String
    let subheadline: String
    let shadeType: String?
    let badgeLabels: [String]

    enum CodingKeys: String, CodingKey {
        case headline, subheadline
        case shadeType = "shade_type"
        case badgeLabels = "badge_labels"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        headline = try container.decode(String.self, forKey: .headline)
        subheadline = try container.decode(String.self, forKey: .subheadline)
        shadeType = try container.decodeIfPresent(String.self, forKey: .shadeType)
        if let labels = try? container.decode([String].self, forKey: .badgeLabels) {
            badgeLabels = labels
        } else {
            badgeLabels = (try? container.decode([String?].self, forKey: .badgeLabels).compactMap { $0 }) ?? []
        }
    }
}

struct TripCompletionSummary: Decodable, Equatable {
    let summaryID: String
    let headline: String
    let body: String
    let stats: TripCompletionStats
    let shareableCard: TripShareableCard?

    enum CodingKeys: String, CodingKey {
        case summaryID = "summary_id"
        case headline, body, stats
        case shareableCard = "shareable_card"
    }
}

actor LayerDataManager {
    private struct CacheEntry {
        let expiresAt: Date
        let data: MapLayerData
    }

    private var cache: [String: CacheEntry] = [:]

    func data(for layer: MapLayerType, bounds: MapBounds, citySlug: String, departureTime: Date?) async throws -> MapLayerData {
        let key = [
            layer.rawValue,
            citySlug,
            String(format: "%.3f", bounds.south),
            String(format: "%.3f", bounds.west),
            String(format: "%.3f", bounds.north),
            String(format: "%.3f", bounds.east),
            departureTime.map { ISO8601DateFormatter().string(from: $0) } ?? "notime"
        ].joined(separator: "|")

        if let cached = cache[key], cached.expiresAt > Date() {
            return cached.data
        }

        let data = try await BrightMapsAPI.fetchMapLayer(
            layer: layer,
            bounds: bounds,
            citySlug: citySlug,
            departureTime: departureTime
        )
        let ttl: TimeInterval = layer == .aqi || layer == .pollen ? 10 * 60 : 30 * 60
        cache[key] = CacheEntry(expiresAt: Date().addingTimeInterval(ttl), data: data)
        return data
    }
}

// MARK: - Layer Data Structs
struct ShadeLayerData: Equatable {
    var polygons: [[[Double]]]  // Array of polygon ring coords [[lng, lat], ...]
    var nonce: UUID = UUID()
    static func == (l: Self, r: Self) -> Bool { l.nonce == r.nonce }
}

struct CrimeLayerData: Equatable {
    struct Point: Equatable {
        var lat: Double; var lng: Double; var severity: String
    }
    var points: [Point]
    var nonce: UUID = UUID()
    static func == (l: Self, r: Self) -> Bool { l.nonce == r.nonce }
}

struct BikeLayerData: Equatable {
    struct Path: Equatable {
        var coords: [[Double]]  // [[lng, lat], ...]
        var type: String        // "lane" | "track" | "path"
    }
    var paths: [Path]
    var nonce: UUID = UUID()
    static func == (l: Self, r: Self) -> Bool { l.nonce == r.nonce }
}

struct AQILayerData: Equatable {
    struct Sample: Equatable {
        var lat: Double
        var lng: Double
        var aqi: Int
        var label: String
        var pedestrianLabel: String
        var confidence: Double
    }
    var samples: [Sample]
    var nonce: UUID = UUID()
    static func == (l: Self, r: Self) -> Bool { l.nonce == r.nonce }
}

struct RestStop: Identifiable, Equatable, Decodable {
    enum Kind: String, Decodable {
        case bench, water, restroom, shelter, cafe
        case bicycleParking = "bicycle_parking"

        var label: String {
            switch self {
            case .bench: return "Bench"
            case .water: return "Water"
            case .restroom: return "Restroom"
            case .shelter: return "Shelter"
            case .cafe: return "Cooling stop"
            case .bicycleParking: return "Bike parking"
            }
        }

        var icon: String {
            switch self {
            case .bench: return "chair.fill"
            case .water: return "drop.fill"
            case .restroom: return "figure.dress.line.vertical.figure"
            case .shelter: return "bus.fill"
            case .cafe: return "cup.and.saucer.fill"
            case .bicycleParking: return "bicycle"
            }
        }

        var color: Color {
            switch self {
            case .bench: return .sageGreen
            case .water: return .rainBlue
            case .restroom: return .skyBlue
            case .shelter: return .forestGreen
            case .cafe: return .brightAmber
            case .bicycleParking: return .terrainGreen
            }
        }
    }

    var id: String
    var kind: Kind
    var name: String
    var lat: Double
    var lng: Double
    var distanceToRouteMeters: Double
    var distanceAlongRouteMeters: Double
    var routeProgress: Double
    var comfortTags: [String]

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, lat, lng
        case distanceToRouteMeters = "distance_to_route_m"
        case distanceAlongRouteMeters = "distance_along_route_m"
        case routeProgress = "route_progress"
        case comfortTags = "comfort_tags"
    }
}

struct RestStopSummary: Equatable, Decodable {
    var count: Int
    var byKind: [String: Int]
    var longestGapMeters: Double

    enum CodingKeys: String, CodingKey {
        case count
        case byKind = "by_kind"
        case longestGapMeters = "longest_gap_m"
    }
}

struct RestStopLayerData: Equatable {
    var stops: [RestStop]
    var nonce: UUID = UUID()
    static func == (l: Self, r: Self) -> Bool { l.nonce == r.nonce }
}

struct ComfortFeedbackRecord: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var routeId: UUID
    var rating: Int
    var shadePercentExperienced: Double
    var comfortScore: Double
    var durationMinutes: Int
    var distanceMiles: Double
    var createdAt: Date
}

struct ComfortCanvasCacheEntry {
    let bounds: MapBounds
    let expiresAt: Date
    let data: ComfortCanvasData
}

private struct RouteCacheEntry {
    let routes: [Route]
    let fetchedAt: Date

    func isFresh(ttl: TimeInterval) -> Bool {
        Date().timeIntervalSince(fetchedAt) < ttl
    }
}

private struct IntelligenceRequestKey: Hashable {
    let origin: String
    let destination: String
    let mode: String
    let preferencesFingerprint: String
}

private struct RouteIntelligenceResult {
    let routes: [Route]
}

private actor RouteIntelligenceCoordinator {
    static let shared = RouteIntelligenceCoordinator()
    private var inFlight: [IntelligenceRequestKey: Task<RouteIntelligenceResult, Error>] = [:]

    func request(
        for key: IntelligenceRequestKey,
        operation: @escaping () async throws -> RouteIntelligenceResult
    ) async throws -> RouteIntelligenceResult {
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task { try await operation() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }
}

private extension Route {
    var hasUsableShadePayload: Bool {
        !shadeSegments.isEmpty
            || shadeSummary?.hasData == true
            || shadeScore > 0
    }

    var hasResolvedShadeUnavailableState: Bool {
        let tier = shadeDataTier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tier == "unsupported"
            || tier == "unavailable"
            || tier == "not_available"
            || tier == "none"
    }

    var hasResolvedShadeIntelligence: Bool {
        hasUsableShadePayload || hasResolvedShadeUnavailableState
    }

    func applyingRouteIntelligence(from intelligence: Route) -> Route {
        var route = self
        let existingShadeResolved = route.hasResolvedShadeIntelligence
        let intelligenceShadeResolved = intelligence.hasResolvedShadeIntelligence
        route.type = intelligence.type
        if intelligenceShadeResolved || !existingShadeResolved {
            route.shadeScore = intelligence.shadeScore
        }
        route.aqiScore = intelligence.aqiScore
        route.noiseScore = intelligence.noiseScore
        route.greenScore = intelligence.greenScore
        route.safetyScore = intelligence.safetyScore
        route.safetyDataAvailable = intelligence.safetyDataAvailable
        route.isRecommended = intelligence.isRecommended
        if let intelligenceName = intelligence.name,
           !Route.isGenericRouteName(intelligenceName) {
            route.name = intelligenceName
        }
        // The backend's synthesized placeholder profile (when its own
        // elevation fetch hasn't resolved yet) is ALWAYS exactly 2 points
        // ([0, net]) — real sampled data has many more (24-50). Checking
        // `count >= 2` couldn't tell a placeholder from real data, so this
        // route-enrichment poll (a separate, independent fetch from the one
        // that gets elevation onto the route first) could clobber
        // already-correct real elevation with a stale zero placeholder if it
        // happened to catch the backend cache in a not-yet-real state.
        let intelligenceHasElevation = intelligence.elevationProfile.count > 2
            || intelligence.elevationGainFt > 0
            || intelligence.elevationLossFt > 0
        if intelligenceHasElevation {
            route.elevationGainFt = intelligence.elevationGainFt
            route.elevationLossFt = intelligence.elevationLossFt
        }
        if !intelligence.shadeSegments.isEmpty || !existingShadeResolved {
            route.shadeSegments = intelligence.shadeSegments
        }
        if intelligence.shadeSummary?.hasData == true || !existingShadeResolved {
            route.shadeSummary = intelligence.shadeSummary
        }
        if intelligence.elevationProfile.count > 2 {
            route.elevationProfile = intelligence.elevationProfile
        }
        if !intelligence.stepSegments.isEmpty {
            // Only adopt the backend's segments if they actually span the route.
            // On long routes the enrichment can return a partial/truncated set,
            // which would shrink the drawn route line to a stub — so keep the full
            // Google step geometry whenever the incoming set doesn't cover the path.
            let incomingMiles = intelligence.stepSegments.reduce(0.0) { $0 + $1.coords.distanceMiles() }
            let routeMiles = route.polylineCoords.distanceMiles()
            if routeMiles <= 0.05 || incomingMiles >= routeMiles * 0.85 {
                route.stepSegments = intelligence.stepSegments
            }
        }
        if !intelligence.mainStreets.isEmpty {
            route.mainStreets = intelligence.mainStreets
        }
        if !intelligence.viaNames.isEmpty {
            route.viaNames = intelligence.viaNames
        }
        route.microclimateScore = intelligence.microclimateScore
        route.heatDeltaF = intelligence.heatDeltaF
        route.coolCorridorPercent = intelligence.coolCorridorPercent
        route.pollenIndex = intelligence.pollenIndex
        route.pollenCategory = intelligence.pollenCategory
        route.airQualityLabel = intelligence.airQualityLabel
        route.airQualitySource = intelligence.airQualitySource
        route.walkScore = intelligence.walkScore
        route.bestDepartureLabel = intelligence.bestDepartureLabel
        route.multimodalSummary = intelligence.multimodalSummary
        route.coverageCity = intelligence.coverageCity
        if intelligenceShadeResolved || !existingShadeResolved {
            route.shadeDataTier = intelligence.shadeDataTier
            route.shadeDataLabel = intelligence.shadeDataLabel
            route.shadeCertified = intelligence.shadeCertified
            route.shadeSegmentColoringEnabled = intelligence.shadeSegmentColoringEnabled
            route.shadeConfidence = intelligence.shadeConfidence
            route.shadeTier = intelligence.shadeTier
            route.shadeSourceTop = intelligence.shadeSourceTop
            route.buildingShadowsIncluded = intelligence.buildingShadowsIncluded
            route.shadeDataYear = intelligence.shadeDataYear
            route.shadeProseSummary = intelligence.shadeProseSummary
            route.treeShadePct = intelligence.treeShadePct
            route.buildingShadePct = intelligence.buildingShadePct
            route.combinedShadePct = intelligence.combinedShadePct
            route.exposedPct = intelligence.exposedPct
        }
        if !intelligence.classifications.isEmpty || route.classifications.isEmpty {
            route.classifications = intelligence.classifications
        }
        route.adaAccessible = intelligence.adaAccessible
        route.adaDataComplete = intelligence.adaDataComplete
        route.classificationDegraded = intelligence.classificationDegraded
        route.bikeInfraCoveragePercent = intelligence.bikeInfraCoveragePercent
        route.protectedBikeCoveragePercent = intelligence.protectedBikeCoveragePercent
        route.carFreeBikeCoveragePercent = intelligence.carFreeBikeCoveragePercent
        route.engine = intelligence.engine ?? route.engine
        route.backendRouteID = intelligence.backendRouteID ?? route.backendRouteID
        route.enrichmentState = intelligence.enrichmentState
        route.analysisUpdatedAt = Date()
        return route
    }
}

// MARK: - Map Bounds

/// Represents a rectangular map region in geographic coordinates.
struct MapBounds: Equatable {
    let south: Double
    let west: Double
    let north: Double
    let east: Double
    
    var tuple: (south: Double, west: Double, north: Double, east: Double) {
        (south, west, north, east)
    }
}

// MARK: - Route Color Scheme

/// Which dimension to use for route segment coloring.
enum RouteColorScheme: String, CaseIterable, Identifiable, Equatable {
    case comfort = "comfort"
    case shade = "shade"
    case safety = "safety"
    case noise = "noise"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .comfort: return "Comfort"
        case .shade: return "Shade"
        case .safety: return "Safety"
        case .noise: return "Noise"
        }
    }
    
    var icon: String {
        switch self {
        case .comfort: return "heart.fill"
        case .shade: return "sun.max.fill"
        case .safety: return "shield.fill"
        case .noise: return "speaker.wave.2.fill"
        }
    }
    
    var accentColor: Color {
        switch self {
        case .comfort: return .skyBlue
        case .shade: return .forestGreen
        case .safety: return .safeGreen
        case .noise: return .sageGreen
        }
    }
}

/// Toggles what the route line on the map actually encodes with color.
/// `.shade` shows WHY a segment is covered (tree/building/both/exposed);
/// `.elevation` shows terrain (climbing/descending/flat) instead.
enum RouteLineDisplayMode: String, CaseIterable, Identifiable, Equatable {
    case shade
    case elevation
    case stress

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shade: return "Shade"
        case .elevation: return "Elevation"
        case .stress: return "Traffic"
        }
    }

    var icon: String {
        switch self {
        case .shade: return "sun.max.fill"
        case .elevation: return "mountain.2.fill"
        case .stress: return "car.fill"
        }
    }

    /// (label, color) pairs for the legend, in display order.
    var legendEntries: [(label: String, color: Color)] {
        switch self {
        case .shade:
            return [
                ("Tree shade", Color(hex: "#2D6A4F")),
                ("Building shade", Color(hex: "#3E7DD4")),
                ("Both", Color(hex: "#3A7E8A")),
                ("Exposed", Color(hex: "#E2483D"))
            ]
        case .elevation:
            return [
                ("Uphill", Color(hex: "#1A6E3A")),
                ("Flat", Color(hex: "#9CA3AF")),
                ("Downhill", Color(hex: "#E2483D"))
            ]
        case .stress:
            return [
                ("Calm", Color(hex: "#2D6A4F")),
                ("Moderate", Color(hex: "#A3B18A")),
                ("Busy", Color(hex: "#D9A441")),
                ("High traffic", Color(hex: "#E2483D"))
            ]
        }
    }
}

// MARK: - AppState
@MainActor
final class AppState: ObservableObject {
    @Published var screenState: ScreenState = .home
    @Published var selectedDestination: Place?
    @Published var availableRoutes: [Route] = []
    @Published var selectedRoute: Route?
    @Published var routePolylineRefreshNonce: Int = 0
    @Published var routeLineDisplayMode: RouteLineDisplayMode = .shade {
        didSet { routePolylineRefreshNonce += 1 }
    }
    @Published var activeRouteSteps: [RouteStep] = []
    @Published var currentStepIndex: Int = 0
    @Published var navigationRemainingMinutes: Int?
    @Published var navigationRemainingDistanceMiles: Double?
    @Published var cameraPosition: CameraPosition = .atlanta
    @Published var isPinpointDestinationSelecting: Bool = false
    @Published var roundTripViaDestinationEnabled: Bool = false
    @Published var environmentConditions: EnvironmentConditions = .placeholder
    @Published var searchQuery: String = ""
    @Published var searchResults: [Place] = []
    @Published var recentSearches: [Place] = []
    @Published var pendingSearchQuery: String = ""
    @Published var pendingCategorySearch: (label: String, nearbyType: String)? = nil
    @Published var savedPlaces: [SavedPlace] = []
    @Published var mapStyleJSON: String = MapStyle.custom
    @Published var isNavigating: Bool = false
    @Published var activeSheet: ActiveSheet? = nil
    @Published var showUpgradePaywall: Bool = false
    @Published var errorMessage: String? = nil
    @Published var fitBoundsRequest: FitBoundsRequest? = nil
    @Published var nearbyPlaces: [Place] = []
    @Published var mapMode: MapMode = .navigate
    @Published var exploreMode: ExploreMode = .comfortCorridors
    @Published var comfortPreference: ComfortPreference = .balanced
    @Published var activeMapLayers: Set<String> = [] {
        didSet {
            let disabledLayers: Set<String> = [
                MapLayerType.shade.rawValue,
                MapLayerType.comfort.rawValue,
                MapLayerType.heatIsland.rawValue,
                MapLayerType.aqi.rawValue,
                MapLayerType.pollen.rawValue,
                MapLayerType.trails.rawValue,
                MapLayerType.noise.rawValue,
                MapLayerType.surface.rawValue,
                MapLayerType.restStops.rawValue
            ]
            let filtered = activeMapLayers.subtracting(disabledLayers)
            if filtered != activeMapLayers {
                activeMapLayers = filtered
                return
            }
            if !activeMapLayers.contains(BrightMapsTheme.LayerID.comfort) {
                comfortCanvasData = nil
            }
            if !activeMapLayers.contains(MapLayerType.amenities.rawValue) {
                layerAmenitiesData = nil
            }
            for key in Array(mapLayerData.keys) where !activeMapLayers.contains(key) {
                mapLayerData[key] = nil
            }
        }
    }
    @Published var mapLayerData: [String: MapLayerData] = [:]
    @Published var mapLayerLoadingIDs: Set<String> = []
    @Published var mapLayerError: String? = nil
    @Published var exploreErrorMessage: String? = nil
    @Published var selectedExploreFeatureID: String? = nil
    @Published var roundTripDurationMinutes: Int = 30
    @Published var trailMinShadePercent: Double = 0
    @Published var tripCompletionSummary: TripCompletionSummary? = nil
    @Published var tripCompletionLoading: Bool = false
    @Published var layerShadeData: ShadeLayerData? = nil
    @Published var layerCrimeData: CrimeLayerData? = nil
    @Published var layerBikeData: BikeLayerData? = nil
    @Published var layerAQIData: AQILayerData? = nil
    @Published var layerRestStopData: RestStopLayerData? = nil
    @Published var layerAmenitiesData: RestStopLayerData? = nil
    @Published var comfortCanvasData: ComfortCanvasData? = nil
    @Published var weatherData: WeatherData = .placeholder
    @Published var routeRestStops: [RestStop] = []
    @Published var routeRestStopSummary: RestStopSummary? = nil
    @Published var isFetchingRouteRestStops: Bool = false
    @Published var restStopResponse: RestStopRouteResponse? = nil
    @Published var restStopLoading: Bool = false
    @Published var restStopError: String? = nil
    @Published var isRouteFetchInProgress: Bool = false
    @Published var isRouteIntelligenceLoading: Bool = false
    @Published private var routeIntelligenceCompletedRouteIDs: Set<UUID> = []
    @Published var comfortFeedbackHistory: [ComfortFeedbackRecord] = []
    @Published var travelMode: TravelMode = .walking
    @Published var mapViewMode: MapViewMode = .standard
    @Published var trafficEnabled: Bool = false
    @Published var transitEnabled: Bool = false
    @Published var bikingEnabled: Bool = false
    @Published var userLocation: CLLocationCoordinate2D? = nil
    /// Tapped Google Maps native POI — set by map delegate, cleared after shown
    @Published var tappedPOI: Place? = nil
    /// Whether transit is available for the current origin → destination pair
    @Published var transitAvailable: Bool = false
    @Published var transitRouteResponse: TransitRouteResponse? = nil
    @Published var selectedTransitRoute: TransitRoute? = nil
    @Published var transitFirstLastMileMode: String = "walk"
    @Published var transitPreferredModes: Set<String> = []
    @Published var transitRoutingPreference: String = "TRANSIT_ROUTING_PREFERENCE_UNSPECIFIED"
    @Published var avoidHighways: Bool = false
    @Published var avoidTolls: Bool = false
    @Published var avoidFerries: Bool = false
    /// nil = depart now, non-nil = user-selected departure time for shade-routing
    @Published var departureDate: Date? = nil
    /// Optional mid-route stop set via "Add Stop". nil = no waypoint.
    @Published var tripWaypoint: Place? = nil
    /// nil = use GPS/camera, non-nil = user explicitly set a custom trip origin.
    @Published var customOrigin: Place? = nil {
        didSet { persistCustomOrigin() }
    }
    @Published var userLocationUpdatedAt: Date? = nil
    @Published var userLocationHorizontalAccuracy: CLLocationAccuracy = .greatestFiniteMagnitude
    /// True while an adaptive reroute API call is in flight during navigation.
    @Published var isRecalculating: Bool = false
    @Published var routeRevealStage: RouteRevealStage = .settled

    // MARK: - Live Navigation (WebSocket)
    @Published var navWebSocketClient: NavWebSocketClient = NavWebSocketClient()
    @Published var liveNavSessionId: String? = nil
    @Published var liveComfortScore: Double = 80.0
    @Published var liveAlerts: [NavComfortAlert] = []
    @Published var liveSegmentIndex: Int = 0
    @Published var pendingRerouteProposal: NavRerouteProposal? = nil
    @Published var liveDistanceToDestinationMeters: Double? = nil
    @Published var liveRouteProgress: Double = 0.0
    @Published var isLiveNavConnected: Bool = false
    @Published var navigationFreeLook: Bool = false
    @Published var navigationOverviewMode: Bool = false
    @Published var navigationRerouting: Bool = false
    @Published var navigationShadeSegments: [ShadeSegment] = []
    @Published var navigationTurnPreviewCoords: [CLLocationCoordinate2D] = []

    @AppStorage("hasCompletedOnboarding") var hasCompletedOnboarding: Bool = false
    @AppStorage("comfortFeedbackHistoryJSON") private var comfortFeedbackHistoryJSON: String = ""

    // MARK: - User Preferences (Parts 4b, 4c, 4d)

    @AppStorage("skinTypeRaw") private var skinTypeRaw: String = FitzpatrickSkinType.type3.rawValue
    @AppStorage("allergyTypesRaw") private var allergyTypesRaw: String = ""
    @AppStorage("walkingPrioritiesRaw") private var walkingPrioritiesRaw: String = [
        WalkingPriority.stayingCool.rawValue,
        WalkingPriority.denseTreeCanopy.rawValue
    ].joined(separator: ",")
    @AppStorage("nightModePreference") var nightModePreference: Bool = false
    @AppStorage("walkingTimePreference") var walkingTimePreference: String = "anytime"
    @AppStorage("bikeAssistModeRaw") private var bikeAssistModeRaw: String = BikeAssistMode.pedal.rawValue
    @AppStorage("routeMaxGradePercent") var routeMaxGradePercent: Int = 12
    @AppStorage("routeMaxElevationGainFt") var routeMaxElevationGainFt: Int = 400
    @AppStorage("avoidHighCrimeAreas") var avoidHighCrimeAreas: Bool = false
    @AppStorage("avoidBusyIntersections") var avoidBusyIntersections: Bool = false
    @AppStorage("avoidGravel") var avoidGravel: Bool = false
    @AppStorage("avoidSteepGrades") var avoidSteepGrades: Bool = false
    @AppStorage("restStopsEnabled") var restStopsEnabled: Bool = false
    @AppStorage("restStopIntervalMinutes") var restStopIntervalMinutes: Int = 30

    var skinType: FitzpatrickSkinType {
        get { FitzpatrickSkinType(rawValue: skinTypeRaw) ?? .type3 }
        set { skinTypeRaw = newValue.rawValue; objectWillChange.send() }
    }

    var allergyTypes: Set<AllergyType> {
        get {
            Set(allergyTypesRaw.split(separator: ",").compactMap { AllergyType(rawValue: String($0)) })
        }
        set {
            allergyTypesRaw = newValue.map(\.rawValue).joined(separator: ",")
            objectWillChange.send()
        }
    }

    var walkingPriorities: Set<WalkingPriority> {
        get {
            Set(walkingPrioritiesRaw.split(separator: ",").compactMap { WalkingPriority(rawValue: String($0)) })
        }
        set {
            walkingPrioritiesRaw = newValue.map(\.rawValue).sorted().joined(separator: ",")
            objectWillChange.send()
        }
    }

    var bikeAssistMode: BikeAssistMode {
        get { BikeAssistMode(rawValue: bikeAssistModeRaw) ?? .pedal }
        set {
            let oldValue = bikeAssistMode
            bikeAssistModeRaw = newValue.rawValue
            objectWillChange.send()
            if oldValue != newValue, travelMode == .bicycling {
                repriceBikeRoutesForCurrentAssist()
            }
        }
    }

    func userPrefsPayload() -> [String: Any] {
        [
            "walking_time": walkingTimePreference,
            "walking_priorities": walkingPriorities.map(\.rawValue).sorted(),
            "skin_type": skinType.rawValue,
            "allergies": allergyTypes.map(\.rawValue).sorted(),
            "route_max_grade_percent": routeMaxGradePercent,
            "route_max_elevation_gain_ft": routeMaxElevationGainFt,
            "avoid_high_crime_areas": avoidHighCrimeAreas,
            "avoid_busy_intersections": avoidBusyIntersections,
            "avoid_gravel": avoidGravel,
            "avoid_steep_grades": avoidSteepGrades,
            "rest_stops_enabled": restStopsEnabled,
            "rest_stop_interval_minutes": restStopIntervalMinutes
        ]
    }

    func applyUserPrefs(_ prefs: [String: Any]) {
        if let walkingTime = prefs["walking_time"] as? String {
            walkingTimePreference = walkingTime
        }
        if let priorityValues = prefs["walking_priorities"] as? [String] {
            walkingPriorities = Set(priorityValues.compactMap(WalkingPriority.init(rawValue:)))
        }
        if let skin = prefs["skin_type"] as? String,
           let value = FitzpatrickSkinType(rawValue: skin) {
            skinType = value
        }
        if let allergyValues = prefs["allergies"] as? [String] {
            allergyTypes = Set(allergyValues.compactMap(AllergyType.init(rawValue:)))
        }
        if let maxGrade = prefs["route_max_grade_percent"] as? Int {
            routeMaxGradePercent = maxGrade
        }
        if let maxGain = prefs["route_max_elevation_gain_ft"] as? Int {
            routeMaxElevationGainFt = maxGain
        }
        if let avoidCrime = prefs["avoid_high_crime_areas"] as? Bool {
            avoidHighCrimeAreas = avoidCrime
        }
        if let avoidBusy = prefs["avoid_busy_intersections"] as? Bool {
            avoidBusyIntersections = avoidBusy
        }
        if let gravel = prefs["avoid_gravel"] as? Bool {
            avoidGravel = gravel
        }
        if let steepGrades = prefs["avoid_steep_grades"] as? Bool {
            avoidSteepGrades = steepGrades
        }
        if let enabled = prefs["rest_stops_enabled"] as? Bool {
            restStopsEnabled = enabled
        }
        if let interval = prefs["rest_stop_interval_minutes"] as? Int {
            restStopIntervalMinutes = Self.supportedRestStopIntervals.contains(interval) ? interval : 30
        }
    }

    /// True when either the user has Night Mode on, or it is currently nighttime.
    var isNightMode: Bool { nightModePreference || Date().isNightTime }

    // MARK: - Auth (Keychain-backed for secure credential storage)
    var sessionToken: String {
        get {
            KeychainHelper.get(forKey: "brightmaps.access_token")
                ?? KeychainHelper.get(forKey: "bmSessionToken")
                ?? ""
        }
        set {
            if newValue.isEmpty {
                KeychainHelper.delete(forKey: "brightmaps.access_token")
                KeychainHelper.delete(forKey: "bmSessionToken")
            } else {
                KeychainHelper.set(newValue, forKey: "brightmaps.access_token")
                KeychainHelper.set(newValue, forKey: "bmSessionToken")
            }
            objectWillChange.send()
        }
    }
    var refreshToken: String {
        get { KeychainHelper.get(forKey: "brightmaps.refresh_token") ?? "" }
        set {
            if newValue.isEmpty { KeychainHelper.delete(forKey: "brightmaps.refresh_token") }
            else { KeychainHelper.set(newValue, forKey: "brightmaps.refresh_token") }
            objectWillChange.send()
        }
    }
    var authProvider: String {
        get { KeychainHelper.get(forKey: "brightmaps.provider") ?? "" }
        set {
            if newValue.isEmpty { KeychainHelper.delete(forKey: "brightmaps.provider") }
            else { KeychainHelper.set(newValue, forKey: "brightmaps.provider") }
            objectWillChange.send()
        }
    }
    var appleUserID: String {
        get { KeychainHelper.get(forKey: "brightmaps.apple_user_id") ?? "" }
        set {
            if newValue.isEmpty { KeychainHelper.delete(forKey: "brightmaps.apple_user_id") }
            else { KeychainHelper.set(newValue, forKey: "brightmaps.apple_user_id") }
            objectWillChange.send()
        }
    }
    var userEmail: String {
        get { KeychainHelper.get(forKey: "bmUserEmail") ?? "" }
        set {
            if newValue.isEmpty { KeychainHelper.delete(forKey: "bmUserEmail") }
            else { KeychainHelper.set(newValue, forKey: "bmUserEmail") }
            objectWillChange.send()
        }
    }
    var userName: String {
        get { KeychainHelper.get(forKey: "bmUserName") ?? "" }
        set {
            if newValue.isEmpty { KeychainHelper.delete(forKey: "bmUserName") }
            else { KeychainHelper.set(newValue, forKey: "bmUserName") }
            objectWillChange.send()
        }
    }
    var isSignedIn: Bool { !sessionToken.isEmpty }

    @Published var favoritePlaceIds: Set<String> = []
    @Published var favoriteRouteIds: Set<String> = []

    func signOut() {
        let tokenToRevoke = sessionToken
        if !tokenToRevoke.isEmpty {
            Task { try? await BrightMapsAPI.signOut(token: tokenToRevoke) }
        }
        Task { @MainActor in
            PurchaseManager.shared.signOutLocally()
        }
        routeIntelligenceTask?.cancel()
        routeIntelligenceTask = nil
        exactRouteDataTask?.cancel()
        exactRouteDataTask = nil
        cancelRouteEnrichmentPolling()
        KeychainHelper.deleteAllBrightMapsCredentials()
        objectWillChange.send()
        favoritePlaceIds.removeAll()
        favoriteRouteIds.removeAll()
        selectedRoute = nil
        selectedTransitRoute = nil
        transitRouteResponse = nil
        transitRoutesByRouteID = [:]
        selectedDestination = nil
        availableRoutes = []
        activeRouteSteps = []
        recentSearches = []
        routeModeCache = [:]
        routeIntelligenceCompletedRouteIDs = []
        isRouteIntelligenceLoading = false
        isRouteFetchInProgress = false
        routeRestStops = []
        routeRestStopSummary = nil
        layerRestStopData = nil
        restStopResponse = nil
        restStopLoading = false
        restStopError = nil
        tripWaypoint = nil
        customOrigin = nil
        stopLiveNavigation()
        navigationFreeLook = false
        navigationOverviewMode = false
        navigationRerouting = false
        navigationShadeSegments = []
        navigationTurnPreviewCoords = []
        screenState = .home
        NotificationCenter.default.post(name: .brightMapsDidSignOut, object: nil)
    }

    func toggleFavoritePlace(_ placeId: String) {
        if favoritePlaceIds.contains(placeId) {
            favoritePlaceIds.remove(placeId)
            if isSignedIn { Task { try? await BrightMapsAPI.removeFavoritePlace(placeId: placeId, token: sessionToken) } }
        } else {
            favoritePlaceIds.insert(placeId)
        }
    }

    func isFavoritePlace(_ placeId: String) -> Bool { favoritePlaceIds.contains(placeId) }

    private var liveNavCancellables = Set<AnyCancellable>()
    private var lastLiveNavPositionSentAt: Date = .distantPast
    private let liveNavSendInterval: TimeInterval = 2.5
    private var nearbySearchTask: Task<Void, Never>? = nil
    private var routeRestStopsTask: Task<Void, Never>? = nil
    private var restStopBaseRoutes: [UUID: Route] = [:]
    private var restStopExcludedPlaceIDs: [UUID: Set<String>] = [:]
    private var restStopExcludedOSMIDs: [UUID: Set<Int>] = [:]
    private let nearbySearchTTL: TimeInterval = 5 * 60
    private let nearbySearchDistanceMeters: CLLocationDistance = 400
    private var nearbyCacheEntry: NearbyPlacesCacheEntry? = nil
    private var comfortCanvasCache: [String: ComfortCanvasCacheEntry] = [:]
    private var liveRouteContextTimer: Timer? = nil
    private var lastAdaptiveWeatherRerouteAt: Date = .distantPast
    private var routeModeCache: [String: RouteCacheEntry] = [:]
    private var exactPolylineRouteDataCache: [String: ExactPolylineRouteDataSnapshot] = [:]
    private var transitRoutesByRouteID: [UUID: TransitRoute] = [:]
    private var routeIntelligenceTask: Task<Void, Never>? = nil
    private var exactRouteDataTask: Task<Void, Never>? = nil
    private var routeEnrichmentTasks: [String: Task<Void, Never>] = [:]
    /// Route IDs still enriching past the normal few-second window — almost
    /// always a first-time cold load of a large city's pedestrian graph
    /// (measured 5-7 minutes for the largest cities). Surfaced so the UI can
    /// show an honest "still preparing this area" message instead of silence.
    @Published var longRunningEnrichmentRouteIDs: Set<String> = []
    private var routeIntelligenceLoadID: Int = 0
    private var comfortCanvasRequestKey: String? = nil
    private var layerDataRequestKeys: [String: String] = [:]
    private let layerDataManager = LayerDataManager()
    private var displayedRouteDestinationKey: String? = nil
    private var lastTransitProbeKey: String? = nil
    private let routeModeCacheTTL: TimeInterval = 4 * 60
    private let exactPolylineRouteDataCacheLimit = 80
    private let customOriginStorageKey = "brightmaps.customPlanningOrigin"

    private struct ExactPolylineRouteDataSnapshot {
        var shadeScore: Double
        var shadeSegments: [RouteShadeSegment]
        var shadeSummary: RouteShadeSummary?
        var shadeTier: String?
        var shadeSourceTop: String?
        var buildingShadowsIncluded: Bool
        var shadeDataYear: String?
        var shadeProseSummary: String?
        var treeShadePct: Double?
        var buildingShadePct: Double?
        var combinedShadePct: Double?
        var exposedPct: Double?
        var shadeDataTier: String
        var shadeDataLabel: String
        var shadeCertified: Bool
        var shadeSegmentColoringEnabled: Bool
        var shadeConfidence: Double
        var elevationGainFt: Int
        var elevationLossFt: Int
        var elevationProfile: [ElevationProfilePoint]

        var hasShadePayload: Bool {
            !shadeSegments.isEmpty
                || shadeSummary?.hasData == true
                || shadeScore > 0
        }

        // count > 2, not >= 2: the backend's placeholder profile (elevation
        // not resolved yet) is always exactly 2 synthesized points. Treating
        // that as "has payload" let a placeholder recorded first permanently
        // block a real result from ever overwriting it in the cache below
        // (`rememberExactPolylineRouteDataIfAvailable` only copies elevation
        // when the existing entry doesn't already "have" it).
        var hasElevationPayload: Bool {
            elevationProfile.count > 2
                || elevationGainFt > 0
                || elevationLossFt > 0
        }

        mutating func copyShade(from other: ExactPolylineRouteDataSnapshot) {
            shadeScore = other.shadeScore
            shadeSegments = other.shadeSegments
            shadeSummary = other.shadeSummary
            shadeTier = other.shadeTier
            shadeSourceTop = other.shadeSourceTop
            buildingShadowsIncluded = other.buildingShadowsIncluded
            shadeDataYear = other.shadeDataYear
            shadeProseSummary = other.shadeProseSummary
            treeShadePct = other.treeShadePct
            buildingShadePct = other.buildingShadePct
            combinedShadePct = other.combinedShadePct
            exposedPct = other.exposedPct
            shadeDataTier = other.shadeDataTier
            shadeDataLabel = other.shadeDataLabel
            shadeCertified = other.shadeCertified
            shadeSegmentColoringEnabled = other.shadeSegmentColoringEnabled
            shadeConfidence = other.shadeConfidence
        }

        mutating func copyElevation(from other: ExactPolylineRouteDataSnapshot) {
            elevationGainFt = other.elevationGainFt
            elevationLossFt = other.elevationLossFt
            elevationProfile = other.elevationProfile
        }
    }

    private var lastWeatherLocation: CLLocation? = nil
    private var lastWeatherFetchAt: Date = .distantPast
    private var isFetchingWeather = false
    private var lastAQILocation: CLLocation? = nil
    private var lastAQIAttemptAt: Date = .distantPast
    private var isFetchingAQI = false
    private let weatherDistanceThresholdMeters: CLLocationDistance = 1000
    private let weatherTimeThresholdSeconds: TimeInterval = 15 * 60

    private struct NearbyPlacesCacheEntry {
        let key: String
        let origin: CLLocation
        let fetchedAt: Date
        let places: [Place]

        func isFresh(ttl: TimeInterval) -> Bool {
            Date().timeIntervalSince(fetchedAt) < ttl
        }
    }

    enum NearbyPlacesTrigger {
        case sheetOpened
        case activeNavigation
    }

    init() {
        if !Self.supportedRestStopIntervals.contains(restStopIntervalMinutes) {
            restStopIntervalMinutes = 30
        }
        loadCustomOrigin()
        bindLiveNavigation()
        loadComfortFeedbackHistory()
        startLiveRouteContextTimer()
    }

    private static let supportedRestStopIntervals = [20, 30, 45, 60]

    // MARK: - Route helpers
    func selectRoute(_ route: Route, refreshExtras: Bool = true) {
        if travelMode == .transit {
            selectedTransitRoute = transitRoutesByRouteID[route.id] ?? selectedTransitRoute
        }
        let comfortRoute = enrichRouteForComfort(routeRespectingShadeTier(route))
        // Never substitute RouteStep.demoSteps here — it's hardcoded Atlanta
        // BeltLine sample data ("Edgewood Ave SE" etc). Falling back to it
        // when the backend hasn't returned real steps yet showed fake
        // turn-by-turn instructions for a different city overlaid on the
        // user's real map. An empty array degrades honestly — the nav HUD
        // already has a real "Continue on route" fallback for no-step state.
        let enrichedSteps = enrichSteps(comfortRoute.steps, for: comfortRoute)
        var selected = comfortRoute
        selected.steps = enrichedSteps
        selectedRoute = selected
        if let index = availableRoutes.firstIndex(where: { $0.id == selected.id }) {
            availableRoutes[index] = selected
        }
        tripCompletionSummary = nil
        activeRouteSteps = enrichedSteps
        if refreshExtras {
            refreshRouteRestStops(for: selected)
        }
    }

    private func routeRespectingShadeTier(_ route: Route) -> Route {
        guard !FeatureGate.isEnabled(.shadeRouting) else { return route }
        var copy = route
        copy.shadeScore = 0
        copy.shadeSegments = []
        copy.shadeSummary = nil
        copy.shadeTier = nil
        copy.shadeSourceTop = nil
        copy.buildingShadowsIncluded = false
        copy.shadeDataYear = nil
        copy.shadeProseSummary = nil
        copy.treeShadePct = nil
        copy.buildingShadePct = nil
        copy.combinedShadePct = nil
        copy.exposedPct = nil
        copy.shadeDataTier = "unsupported"
        copy.shadeDataLabel = "unsupported"
        copy.shadeCertified = false
        copy.shadeSegmentColoringEnabled = false
        copy.shadeConfidence = 0
        return copy
    }

    private func routesRespectingShadeTier(_ routes: [Route]) -> [Route] {
        guard !FeatureGate.isEnabled(.shadeRouting) else { return routes }
        return routes.map(routeRespectingShadeTier)
    }

    func setAvailableRoutes(
        _ routes: [Route],
        selectRecommended: Bool = true,
        refreshExtras: Bool = true,
        preferredRouteID: UUID? = nil,
        preferredRouteType: RouteType? = nil,
        preferredRouteName: String? = nil
    ) {
        let reusable = applyExactPolylineRouteDataReuse(to: routesRespectingShadeTier(routes))
        let enrichedRoutes = namedRoutes(reusable.routes.map(enrichRouteForComfort))
        restStopBaseRoutes = [:]
        restStopExcludedPlaceIDs = [:]
        restStopExcludedOSMIDs = [:]
        restStopResponse = nil
        restStopError = nil
        availableRoutes = enrichedRoutes
        let currentIDs = Set(enrichedRoutes.map(\.id))
        routeIntelligenceCompletedRouteIDs = routeIntelligenceCompletedRouteIDs.intersection(currentIDs)

        guard selectRecommended else { return }
        let preferredName = preferredRouteName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let selectedByID = preferredRouteID.flatMap { id in enrichedRoutes.first(where: { $0.id == id }) }
        let selectedByName = preferredName.flatMap { name in
            enrichedRoutes.first { route in
                route.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name
            }
        }
        let selectedByType = preferredRouteType.flatMap { type in enrichedRoutes.first(where: { $0.type == type }) }
        if let selected = selectedByID ?? selectedByName ?? selectedByType ?? enrichedRoutes.first(where: { $0.isRecommended }) ?? enrichedRoutes.first {
            selectRoute(selected, refreshExtras: refreshExtras)
        } else {
            selectedRoute = nil
            activeRouteSteps = []
        }
    }

    func startNavigation() {
        if travelMode == .transit && !FeatureGate.isEnabled(.transitLiveNavigation) {
            showUpgradePaywall = true
            return
        }
        guard let route = selectedRoute else { return }
        if activeRouteSteps.isEmpty {
            // See selectRoute — never fall back to RouteStep.demoSteps here;
            // it's hardcoded Atlanta sample data and would show fake
            // turn-by-turn instructions for the wrong city during a real
            // navigation session.
            let enrichedSteps = enrichSteps(route.steps, for: route)
            activeRouteSteps = enrichedSteps
            selectedRoute?.steps = enrichedSteps
        }

        let startCoord: CLLocationCoordinate2D
        if let customOrigin {
            startCoord = customOrigin.coordinate
        } else if let first = route.polylineCoords.first {
            startCoord = first
        } else if let first = activeRouteSteps.first {
            startCoord = first.coordinate
        } else if let loc = userLocation {
            startCoord = loc
        } else {
            showError("Waiting for a valid route start before navigation.")
            return
        }

        isNavigating = true
        navigationRemainingMinutes = max(1, route.durationMinutes)
        navigationRemainingDistanceMiles = max(0, route.distanceMiles)
        routeRevealStage = .settled
        screenState = .activeNavigation
        currentStepIndex = 0
        cameraPosition = CameraPosition(
            latitude: startCoord.latitude,
            longitude: startCoord.longitude,
            zoom: 17,
            bearing: 0,
            viewingAngle: 45
        )
    }

    func endNavigation() {
        stopLiveNavigation()          // disconnect WebSocket + clear live state
        cancelRouteEnrichmentPolling()
        isNavigating = false
        isRecalculating = false
        navigationFreeLook = false
        navigationOverviewMode = false
        navigationRerouting = false
        navigationShadeSegments = []
        navigationTurnPreviewCoords = []
        screenState = .home
        selectedRoute = nil
        selectedDestination = nil
        availableRoutes = []
        routeIntelligenceCompletedRouteIDs = []
        activeRouteSteps = []
        displayedRouteDestinationKey = nil
        currentStepIndex = 0
        navigationRemainingMinutes = nil
        navigationRemainingDistanceMiles = nil
        tripWaypoint = nil
        // Return to user location, reset bearing/tilt
        let loc = userLocation
        cameraPosition = CameraPosition(
            latitude: loc?.latitude ?? 33.7490,
            longitude: loc?.longitude ?? -84.3880,
            zoom: 15,
            bearing: 0,
            viewingAngle: 0
        )
    }

    func saveDestination(_ place: Place) {
        guard !savedPlaces.contains(where: { $0.place.id == place.id }) else { return }
        savedPlaces.append(SavedPlace(id: UUID(), place: place, savedAt: Date(), note: nil))
    }

    func addRecentSearch(_ place: Place) {
        recentSearches.removeAll { $0.id == place.id }
        recentSearches.insert(place, at: 0)
        if recentSearches.count > 10 { recentSearches = Array(recentSearches.prefix(10)) }
    }

    func setPlanningOrigin(_ place: Place) {
        guard let normalized = normalizedPlanningPlace(place) else {
            showError("That starting point did not include a usable map location. Try selecting it again from search.")
            return
        }
        customOrigin = normalized
    }

    func resetPlanningOriginToCurrentLocation() {
        customOrigin = nil
    }

    private func loadCustomOrigin() {
        guard let data = UserDefaults.standard.data(forKey: customOriginStorageKey),
              let decoded = try? JSONDecoder().decode(Place.self, from: data) else { return }
        guard let normalized = normalizedPlanningPlace(decoded) else {
            UserDefaults.standard.removeObject(forKey: customOriginStorageKey)
            customOrigin = nil
            return
        }
        customOrigin = normalized
    }

    private func persistCustomOrigin() {
        guard let customOrigin else {
            UserDefaults.standard.removeObject(forKey: customOriginStorageKey)
            return
        }
        guard isUsableRouteCoordinate(customOrigin.coordinate) else {
            UserDefaults.standard.removeObject(forKey: customOriginStorageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(customOrigin) else { return }
        UserDefaults.standard.set(data, forKey: customOriginStorageKey)
    }

    private func normalizedPlanningPlace(_ place: Place) -> Place? {
        let anchor = selectedDestination?.coordinate ?? userLocation ?? cameraPosition.coordinate
        guard let coordinate = normalizedRouteCoordinate(place.coordinate, anchor: anchor) else { return nil }
        var normalized = place
        normalized.coordinate = coordinate
        return normalized
    }

    private func normalizedRouteCoordinate(
        _ coordinate: CLLocationCoordinate2D,
        anchor: CLLocationCoordinate2D?
    ) -> CLLocationCoordinate2D? {
        let swapped = CLLocationCoordinate2D(
            latitude: coordinate.longitude,
            longitude: coordinate.latitude
        )

        if isUsableRouteCoordinate(coordinate) {
            if isLikelySwappedCoordinate(coordinate, swapped: swapped, anchor: anchor) {
                return swapped
            }
            return coordinate
        }

        if isUsableRouteCoordinate(swapped) {
            return swapped
        }
        return nil
    }

    private func isLikelySwappedCoordinate(
        _ coordinate: CLLocationCoordinate2D,
        swapped: CLLocationCoordinate2D,
        anchor: CLLocationCoordinate2D?
    ) -> Bool {
        guard let anchor,
              isUsableRouteCoordinate(anchor),
              isUsableRouteCoordinate(swapped) else { return false }

        let currentDistance = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            .distance(from: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude))
        let swappedDistance = CLLocation(latitude: swapped.latitude, longitude: swapped.longitude)
            .distance(from: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude))

        return currentDistance > 1_000_000
            && swappedDistance < min(currentDistance * 0.25, 300_000)
    }

    private func isUsableRouteCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard coordinate.latitude.isFinite,
              coordinate.longitude.isFinite,
              CLLocationCoordinate2DIsValid(coordinate) else { return false }
        return abs(coordinate.latitude) > 0.0001 || abs(coordinate.longitude) > 0.0001
    }

    func showError(_ message: String) {
        errorMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if errorMessage == message { errorMessage = nil }
        }
    }

    private var _routeFetchEpoch = 0
    private let routeFreshLocationAge: TimeInterval = 120
    private let routeMaxLastKnownLocationAge: TimeInterval = 30 * 60
    private let routeMaxLocationAccuracy: CLLocationAccuracy = 500

    func clearRoutesForModeChange() {
        cancelRouteEnrichmentPolling()
        availableRoutes = []
        selectedRoute = nil
        selectedTransitRoute = nil
        transitRouteResponse = nil
        transitRoutesByRouteID = [:]
        activeRouteSteps = []
        displayedRouteDestinationKey = nil
        routeIntelligenceCompletedRouteIDs = []
    }

    func beginPinpointDestinationSelection() {
        pinnedPreview = nil
        pinnedCoordinate = nil
        isPinpointDestinationSelecting = true
        screenState = .home
    }

    func cancelPinpointDestinationSelection() {
        isPinpointDestinationSelecting = false
    }

    func routeToPinpointDestination() {
        let destination = cameraPosition.coordinate
        isPinpointDestinationSelecting = false
        let place = Place(
            id: UUID(),
            placeId: nil,
            name: "Pinned destination",
            address: String(format: "%.5f, %.5f", destination.latitude, destination.longitude),
            coordinate: destination,
            category: "pin",
            rating: 0,
            distance: 0,
            isOpen: nil,
            hours: "",
            description: "Selected on map"
        )
        selectedDestination = place
        Task { @MainActor in
            await fetchRoutes(to: destination)
        }
    }

    func holdRoutePlanningForCustomOrigin() {
        _routeFetchEpoch += 1
        cancelRouteEnrichmentPolling()
        isRouteFetchInProgress = false
        availableRoutes = []
        selectedRoute = nil
        selectedTransitRoute = nil
        transitRouteResponse = nil
        transitRoutesByRouteID = [:]
        activeRouteSteps = []
        displayedRouteDestinationKey = nil
        routeRevealStage = .settled
        routeIntelligenceCompletedRouteIDs = []
    }

    func switchTravelMode(to mode: TravelMode, destination: CLLocationCoordinate2D) {
        guard travelMode != mode else { return }

        let previousRoutes = availableRoutes
        travelMode = mode
        routeRevealStage = .settled

        if let origin = routeOrigin(),
           let cached = routeModeCache[routeCacheKey(origin: origin, destination: destination, mode: mode)] {
            setAvailableRoutes(cached.routes)
        } else if !previousRoutes.isEmpty {
            setAvailableRoutes(estimatedRoutes(previousRoutes, for: mode), refreshExtras: false)
        } else {
            isRouteFetchInProgress = true
        }

        Task { await fetchRoutes(to: destination) }
    }

    private func estimatedRoutes(_ routes: [Route], for mode: TravelMode) -> [Route] {
        routes.map { route in
            var adjusted = route
            let miles = max(0.05, route.distanceMiles)
            switch mode {
            case .walking:
                adjusted.durationMinutes = max(1, Int(((miles / 3.1) * 60).rounded()))
            case .bicycling:
                adjusted.durationMinutes = max(1, Int(((miles / bikeAssistMode.cruisingMPH) * 60).rounded()))
            case .transit:
                adjusted.durationMinutes = max(1, Int(Double(route.durationMinutes) * 0.85))
            }
            adjusted.bestDepartureLabel = "Updating"
            return adjusted
        }
    }

    // MARK: - Fetch routes
    func updateUserLocation(_ location: CLLocation) {
        guard location.horizontalAccuracy > 0 else { return }
        userLocation = location.coordinate
        userLocationUpdatedAt = location.timestamp
        userLocationHorizontalAccuracy = location.horizontalAccuracy
    }

    private var hasRouteGradeLocation: Bool {
        guard userLocation != nil,
              let updatedAt = userLocationUpdatedAt else { return false }
        let age = abs(updatedAt.timeIntervalSinceNow)
        return age <= routeFreshLocationAge && userLocationHorizontalAccuracy <= 250
    }

    private var routeUsableLastKnownLocation: CLLocationCoordinate2D? {
        guard let location = userLocation,
              let updatedAt = userLocationUpdatedAt,
              userLocationHorizontalAccuracy > 0,
              userLocationHorizontalAccuracy <= routeMaxLocationAccuracy else { return nil }

        let age = abs(updatedAt.timeIntervalSinceNow)
        guard age <= routeMaxLastKnownLocationAge else { return nil }
        return location
    }

    private func routeLocationError() -> String {
        if userLocation == nil {
            return "Waiting for your current location. Tap the location button or choose an origin."
        }
        if userLocationHorizontalAccuracy > routeMaxLocationAccuracy {
            return "Current location is too imprecise for routing. Enable Precise Location or choose an origin."
        }
        return "Couldn't confirm your current location. Tap the location button or choose an origin."
    }

    private func roundedRouteCoordinate(_ coordinate: CLLocationCoordinate2D) -> String {
        let latitude = (coordinate.latitude * 10_000).rounded() / 10_000
        let longitude = (coordinate.longitude * 10_000).rounded() / 10_000
        return "\(latitude),\(longitude)"
    }

    private func departureCacheBucket() -> String {
        guard let departureDate else { return "now" }
        return String(Int(departureDate.timeIntervalSince1970 / 300))
    }

    private func routeCacheKey(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        mode: TravelMode? = nil
    ) -> String {
        let mode = mode ?? travelMode
        let waypoint = tripWaypoint.map { roundedRouteCoordinate($0.coordinate) } ?? "none"
        let avoid = "\(avoidHighways ? 1 : 0)\(avoidTolls ? 1 : 0)\(avoidFerries ? 1 : 0)"
        let preferences = [
            "\(Int(backendShadePreference * 100))",
            "\(Int(backendSafetyPreference * 100))",
            "\(routeMaxGradePercent)",
            "\(routeMaxElevationGainFt)",
            "\(avoidHighCrimeAreas ? 1 : 0)",
            "\(avoidBusyIntersections ? 1 : 0)",
            "\(avoidGravel ? 1 : 0)",
            "\(avoidSteepGrades ? 1 : 0)",
            "\(restStopsEnabled ? 1 : 0)",
            "\(restStopIntervalMinutes)"
        ].joined(separator: ":")
        let bike = mode == .bicycling ? bikeAssistMode.rawValue : "none"
        return [
            mode.googleMode,
            roundedRouteCoordinate(origin),
            roundedRouteCoordinate(destination),
            waypoint,
            avoid,
            departureCacheBucket(),
            preferences,
            bike
        ].joined(separator: "|")
    }

    private func cacheRoutes(_ routes: [Route], origin: CLLocationCoordinate2D, destination: CLLocationCoordinate2D) {
        routeModeCache[routeCacheKey(origin: origin, destination: destination)] = RouteCacheEntry(
            routes: routes,
            fetchedAt: Date()
        )
    }

    private func exactPolylineSignature(for route: Route) -> String? {
        let coords = route.polylineCoords
        guard coords.count >= 2 else { return nil }
        let points = coords.map { coordinate -> String in
            let lat = Int((coordinate.latitude * 1_000_000).rounded())
            let lon = Int((coordinate.longitude * 1_000_000).rounded())
            return "\(lat),\(lon)"
        }
        return "\(coords.count)|" + points.joined(separator: ";")
    }

    private func snapshotExactPolylineRouteData(from route: Route) -> ExactPolylineRouteDataSnapshot {
        ExactPolylineRouteDataSnapshot(
            shadeScore: route.shadeScore,
            shadeSegments: route.shadeSegments,
            shadeSummary: route.shadeSummary,
            shadeTier: route.shadeTier,
            shadeSourceTop: route.shadeSourceTop,
            buildingShadowsIncluded: route.buildingShadowsIncluded,
            shadeDataYear: route.shadeDataYear,
            shadeProseSummary: route.shadeProseSummary,
            treeShadePct: route.treeShadePct,
            buildingShadePct: route.buildingShadePct,
            combinedShadePct: route.combinedShadePct,
            exposedPct: route.exposedPct,
            shadeDataTier: route.shadeDataTier,
            shadeDataLabel: route.shadeDataLabel,
            shadeCertified: route.shadeCertified,
            shadeSegmentColoringEnabled: route.shadeSegmentColoringEnabled,
            shadeConfidence: route.shadeConfidence,
            elevationGainFt: route.elevationGainFt,
            elevationLossFt: route.elevationLossFt,
            elevationProfile: route.elevationProfile
        )
    }

    /// Ranks the backend's shade_tier ("full_fusion" | "nlcd_national" |
    /// "canopy_fallback" | ...) so the cache can upgrade to a better result
    /// later, not just accept whichever result happened to arrive first.
    /// Routes get a fast, real-but-lower-fidelity interim shade estimate
    /// (e.g. "precomputed_canopy") while the background enrichment pipeline
    /// computes the full building+canopy fusion ("full_fusion") — without
    /// ranking, the old "!existing.hasShadePayload" check treated having ANY
    /// payload as final, permanently locking every route to its interim
    /// numbers and colors even after the accurate result landed. NOTE: this
    /// must read Route.shadeTier (the raw backend tier), not
    /// Route.shadeDataTier — that's a separate UI confidence-label field
    /// ("deterministic"/"unknown"/"unverified") that never holds these
    /// values, which silently made an earlier version of this ranking a
    /// no-op.
    private static func shadeTierRank(_ tier: String?) -> Int {
        switch tier?.lowercased() {
        case "full_fusion": return 3
        case "precomputed_canopy", "postgis_route_shade_segments", "nlcd_canopy_precomputed": return 2
        case "nlcd_national": return 1
        default: return 0
        }
    }

    private func rememberExactPolylineRouteDataIfAvailable(from route: Route) {
        guard let signature = exactPolylineSignature(for: route) else { return }
        let incoming = snapshotExactPolylineRouteData(from: route)
        guard incoming.hasShadePayload || incoming.hasElevationPayload else { return }

        if var existing = exactPolylineRouteDataCache[signature] {
            var changed = false
            if incoming.hasShadePayload,
               !existing.hasShadePayload
                   || Self.shadeTierRank(incoming.shadeTier) > Self.shadeTierRank(existing.shadeTier) {
                existing.copyShade(from: incoming)
                changed = true
            }
            if !existing.hasElevationPayload && incoming.hasElevationPayload {
                existing.copyElevation(from: incoming)
                changed = true
            }
            if changed {
                exactPolylineRouteDataCache[signature] = existing
            }
        } else {
            exactPolylineRouteDataCache[signature] = incoming
        }

        if exactPolylineRouteDataCache.count > exactPolylineRouteDataCacheLimit,
           let firstKey = exactPolylineRouteDataCache.keys.first {
            exactPolylineRouteDataCache.removeValue(forKey: firstKey)
        }
    }

    private func applyExactPolylineRouteDataReuse(to routes: [Route]) -> (routes: [Route], didApply: Bool) {
        routes.forEach { rememberExactPolylineRouteDataIfAvailable(from: $0) }

        var didApply = false
        let updated = routes.map { route -> Route in
            guard let signature = exactPolylineSignature(for: route),
                  let snapshot = exactPolylineRouteDataCache[signature] else {
                return route
            }
            var copy = route
            if snapshot.hasShadePayload {
                copy.shadeScore = snapshot.shadeScore
                copy.shadeSegments = snapshot.shadeSegments
                copy.shadeSummary = snapshot.shadeSummary
                copy.shadeTier = snapshot.shadeTier
                copy.shadeSourceTop = snapshot.shadeSourceTop
                copy.buildingShadowsIncluded = snapshot.buildingShadowsIncluded
                copy.shadeDataYear = snapshot.shadeDataYear
                copy.shadeProseSummary = snapshot.shadeProseSummary
                copy.treeShadePct = snapshot.treeShadePct
                copy.buildingShadePct = snapshot.buildingShadePct
                copy.combinedShadePct = snapshot.combinedShadePct
                copy.exposedPct = snapshot.exposedPct
                copy.shadeDataTier = snapshot.shadeDataTier
                copy.shadeDataLabel = snapshot.shadeDataLabel
                copy.shadeCertified = snapshot.shadeCertified
                copy.shadeSegmentColoringEnabled = snapshot.shadeSegmentColoringEnabled || !snapshot.shadeSegments.isEmpty
                copy.shadeConfidence = snapshot.shadeConfidence
                didApply = true
            }
            if snapshot.hasElevationPayload {
                copy.elevationGainFt = snapshot.elevationGainFt
                copy.elevationLossFt = snapshot.elevationLossFt
                copy.elevationProfile = snapshot.elevationProfile
                didApply = true
            }
            return copy
        }

        return (updated, didApply)
    }

    private func resetRoutePreviewCamera() {
        cameraPosition = CameraPosition(
            latitude: cameraPosition.latitude,
            longitude: cameraPosition.longitude,
            zoom: cameraPosition.zoom,
            bearing: 0,
            viewingAngle: 0
        )
    }

    private func maybeProbeTransitAvailability(origin: CLLocationCoordinate2D, destination: CLLocationCoordinate2D) {
        guard travelMode != .transit else {
            transitAvailable = !availableRoutes.isEmpty
            return
        }

        let probeKey = [
            roundedRouteCoordinate(origin),
            roundedRouteCoordinate(destination),
            tripWaypoint.map { roundedRouteCoordinate($0.coordinate) } ?? "none",
            departureCacheBucket()
        ].joined(separator: "|")
        guard lastTransitProbeKey != probeKey else { return }
        lastTransitProbeKey = probeKey

        Task {
            let transitRoutes = try? await BrightMapsAPI.fetchTransitRoutes(
                from: origin,
                to: destination,
                departureDate: FeatureGate.isEnabled(.transitDepartureTimePicker) ? departureDate : nil,
                firstLastMileMode: "walk",
                authToken: sessionToken
            )
            await MainActor.run {
                self.transitAvailable = !(transitRoutes?.alternatives ?? []).isEmpty
            }
        }
    }

    // MARK: - Fetch routes
    func fetchRoutes(
        from providedOrigin: CLLocationCoordinate2D? = nil,
        to destination: CLLocationCoordinate2D
    ) async {
        _routeFetchEpoch += 1
        let epoch = _routeFetchEpoch
        exactRouteDataTask?.cancel()
        cancelRouteEnrichmentPolling()
        isRouteFetchInProgress = true
        defer {
            if _routeFetchEpoch == epoch {
                isRouteFetchInProgress = false
            }
        }

        guard let origin = await waitForRouteOrigin(providedOrigin) else {
            showError(routeLocationError())
            return
        }
        guard isUsableRouteCoordinate(origin),
              isUsableRouteCoordinate(destination) else {
            if customOrigin != nil, !isUsableRouteCoordinate(origin) {
                customOrigin = nil
            }
            showError("That start or destination did not include a usable map location. Choose it again from search.")
            return
        }

        if roundTripViaDestinationEnabled && travelMode != .transit {
            await fetchRoundTripViaDestination(origin: origin, via: destination, epoch: epoch)
            return
        }

        let cacheKey = routeCacheKey(origin: origin, destination: destination)
        let destinationKey = roundedRouteCoordinate(destination)
        let priorSelectedID = selectedRoute?.id
        let priorSelectedType = selectedRoute?.type
        let priorSelectedName = selectedRoute?.name
        screenState = .routePreview
        resetRoutePreviewCamera()
        if displayedRouteDestinationKey != nil,
           displayedRouteDestinationKey != destinationKey {
            availableRoutes = []
            selectedRoute = nil
            activeRouteSteps = []
            routeIntelligenceCompletedRouteIDs = []
        }

        if travelMode != .transit, let cached = routeModeCache[cacheKey] {
            let cachedRoutes = cached.routes
            cacheRoutes(cachedRoutes, origin: origin, destination: destination)
            setAvailableRoutes(
                cachedRoutes,
                preferredRouteID: priorSelectedID,
                preferredRouteType: priorSelectedType,
                preferredRouteName: priorSelectedName
            )
            displayedRouteDestinationKey = destinationKey
            screenState = .routePreview
            resetRoutePreviewCamera()

            if cached.isFresh(ttl: routeModeCacheTTL) {
                maybeProbeTransitAvailability(origin: origin, destination: destination)
                startRouteEnrichmentPolling(
                    for: cachedRoutes,
                    origin: origin,
                    destination: destination,
                    epoch: epoch
                )
                refreshRouteIntelligenceIfNeeded(
                    origin: origin,
                    destination: destination,
                    epoch: epoch
                )
                refreshExactPolylineRouteData(
                    routes: cachedRoutes,
                    origin: origin,
                    destination: destination,
                    epoch: epoch
                )
                return
            }
        }

        do {
            let routes = try await fetchRoutesForCurrentMode(from: origin, to: destination)
            guard _routeFetchEpoch == epoch else { return }
            if travelMode != .transit {
                cacheRoutes(routes, origin: origin, destination: destination)
            }
            setAvailableRoutes(
                routes,
                preferredRouteID: priorSelectedID,
                preferredRouteType: priorSelectedType,
                preferredRouteName: priorSelectedName
            )
            displayedRouteDestinationKey = destinationKey
            screenState = .routePreview
            resetRoutePreviewCamera()
            maybeProbeTransitAvailability(origin: origin, destination: destination)
            startRouteEnrichmentPolling(
                for: routes,
                origin: origin,
                destination: destination,
                epoch: epoch
            )
            refreshRouteIntelligenceIfNeeded(
                origin: origin,
                destination: destination,
                epoch: epoch
            )
            refreshExactPolylineRouteData(
                routes: routes,
                origin: origin,
                destination: destination,
                epoch: epoch
            )
        } catch {
            guard _routeFetchEpoch == epoch else { return }
            if travelMode == .transit {
                transitAvailable = false
                transitRouteResponse = nil
                transitRoutesByRouteID = [:]
                selectedTransitRoute = nil
                setAvailableRoutes([])
                displayedRouteDestinationKey = destinationKey
                screenState = .routePreview
                resetRoutePreviewCamera()
                showError("We couldn't find transit routes right now. Try a different departure time or nearby stop.")
            } else {
                showError("Couldn't load routes — check your connection and try again.")
            }
        }
    }

    func routeOrigin(_ providedOrigin: CLLocationCoordinate2D? = nil) -> CLLocationCoordinate2D? {
        if let customOrigin {
            if let normalized = normalizedPlanningPlace(customOrigin) {
                if normalized.coordinate != customOrigin.coordinate {
                    self.customOrigin = normalized
                }
                return normalized.coordinate
            }
            self.customOrigin = nil
        }
        if let providedOrigin, isUsableRouteCoordinate(providedOrigin) { return providedOrigin }
        if hasRouteGradeLocation, let userLocation, isUsableRouteCoordinate(userLocation) { return userLocation }
        if let lastKnown = routeUsableLastKnownLocation, isUsableRouteCoordinate(lastKnown) { return lastKnown }
        return nil
    }

    private func waitForRouteOrigin(_ providedOrigin: CLLocationCoordinate2D?) async -> CLLocationCoordinate2D? {
        if let origin = routeOrigin(providedOrigin) { return origin }
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let origin = routeOrigin(providedOrigin) { return origin }
        }
        return nil
    }

    private func fetchRoutesForCurrentMode(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> [Route] {
        if travelMode == .transit {
            let response = try await BrightMapsAPI.fetchTransitRoutes(
                from: origin,
                to: destination,
                departureDate: FeatureGate.isEnabled(.transitDepartureTimePicker) ? departureDate : nil,
                firstLastMileMode: FeatureGate.isEnabled(.transitBikeFirstLastMile) ? transitFirstLastMileMode : "walk",
                preferredModes: Array(transitPreferredModes),
                routingPreference: transitRoutingPreference,
                authToken: sessionToken
            )
            transitRouteResponse = response
            transitAvailable = !response.alternatives.isEmpty

            var routeMap: [UUID: TransitRoute] = [:]
            let routes = response.alternatives.map { alternative in
                let converted = alternative.asBrightMapsRoute()
                routeMap[converted.id] = alternative
                return converted
            }
            transitRoutesByRouteID = routeMap
            selectedTransitRoute = response.alternatives.first(where: \.isRecommended) ?? response.alternatives.first
            return routes
        }

        let routes = try await BrightMapsAPI.fetchRoutes(
            from: origin,
            to: destination,
            mode: travelMode.googleMode,
            waypoint: tripWaypoint?.coordinate,
            avoidHighways: avoidHighways,
            avoidTolls: avoidTolls,
            avoidFerries: avoidFerries,
            departureDate: departureDate,
            shadePreference: FeatureGate.isEnabled(.shadeRouting) ? backendShadePreference : 0,
            safetyPreference: backendSafetyPreference,
            maxGradePercent: routeMaxGradePercent,
            maxElevationGainFt: routeMaxElevationGainFt,
            avoidBusyIntersections: avoidBusyIntersections,
            avoidGravel: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidGravel : false,
            avoidSteepGrades: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidSteepGrades : false,
            restStopsEnabled: false,
            restStopIntervalMinutes: 30,
            bikeType: travelMode == .bicycling ? bikeAssistMode.rawValue : BikeAssistMode.pedal.rawValue,
            authToken: sessionToken
        )
        return applyBikeAssistIfNeeded(to: routes)
    }

    private func fetchPointToPointRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> [Route] {
        let routes = try await BrightMapsAPI.fetchRoutes(
            from: origin,
            to: destination,
            mode: travelMode.googleMode,
            waypoint: nil,
            avoidHighways: avoidHighways,
            avoidTolls: avoidTolls,
            avoidFerries: avoidFerries,
            departureDate: departureDate,
            shadePreference: FeatureGate.isEnabled(.shadeRouting) ? backendShadePreference : 0,
            safetyPreference: backendSafetyPreference,
            maxGradePercent: routeMaxGradePercent,
            maxElevationGainFt: routeMaxElevationGainFt,
            avoidBusyIntersections: avoidBusyIntersections,
            avoidGravel: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidGravel : false,
            avoidSteepGrades: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidSteepGrades : false,
            restStopsEnabled: false,
            restStopIntervalMinutes: 30,
            bikeType: travelMode == .bicycling ? bikeAssistMode.rawValue : BikeAssistMode.pedal.rawValue,
            authToken: sessionToken
        )
        return applyBikeAssistIfNeeded(to: routes)
    }

    private func refreshExactPolylineRouteData(
        routes: [Route],
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        epoch: Int
    ) {
        guard travelMode == .walking || travelMode == .bicycling else { return }
        exactRouteDataTask?.cancel()
        let mode = travelMode
        let destinationKey = roundedRouteCoordinate(destination)
        let includeShade = FeatureGate.isEnabled(.shadeRouting)

        exactRouteDataTask = Task {
            var enriched = routes
            if includeShade {
                enriched = await BrightMapsAPI.routesWithNationwideShade(enriched)
            }
            #if DEBUG
            print("[ShadeDebug] refreshExactPolylineRouteData includeShade=\(includeShade) enrichedSegmentCounts=\(enriched.map(\.shadeSegments.count))")
            #endif
            guard !Task.isCancelled else { return }
            enriched = await BrightMapsAPI.routesWithImmediateElevationStats(enriched)
            guard !Task.isCancelled,
                  self._routeFetchEpoch == epoch,
                  self.travelMode == mode,
                  self.displayedRouteDestinationKey == destinationKey else {
                #if DEBUG
                print("[ShadeDebug] refreshExactPolylineRouteData ABORTED before apply — cancelled=\(Task.isCancelled) epochMatch=\(self._routeFetchEpoch == epoch) modeMatch=\(self.travelMode == mode) destMatch=\(self.displayedRouteDestinationKey == destinationKey)")
                #endif
                return
            }

            enriched.forEach { self.rememberExactPolylineRouteDataIfAvailable(from: $0) }
            let reusable = self.applyExactPolylineRouteDataReuse(to: self.availableRoutes)
            #if DEBUG
            print("[ShadeDebug] applyExactPolylineRouteDataReuse didApply=\(reusable.didApply) resultingSegmentCounts=\(reusable.routes.map(\.shadeSegments.count))")
            #endif
            guard reusable.didApply else { return }

            let selectedID = self.selectedRoute?.id
            let displayRoutes = self.namedRoutes(
                self.routesRespectingShadeTier(self.applyBikeAssistIfNeeded(to: reusable.routes))
            )
            self.availableRoutes = displayRoutes
            if let selectedID,
               let selected = displayRoutes.first(where: { $0.id == selectedID }) {
                self.selectRoute(selected, refreshExtras: false)
            }
            self.cacheRoutes(displayRoutes, origin: origin, destination: destination)
            self.routePolylineRefreshNonce += 1
        }
    }

    private func fetchRoundTripViaDestination(
        origin: CLLocationCoordinate2D,
        via destination: CLLocationCoordinate2D,
        epoch: Int
    ) async {
        let destinationKey = roundedRouteCoordinate(destination)
        screenState = .routePreview
        resetRoutePreviewCamera()
        availableRoutes = []
        selectedRoute = nil
        activeRouteSteps = []
        routeIntelligenceCompletedRouteIDs = []

        do {
            async let outboundCandidates = fetchPointToPointRoutes(from: origin, to: destination)
            async let returnCandidates = fetchPointToPointRoutes(from: destination, to: origin)
            let outbound = try await outboundCandidates
            let returnRoutes = try await returnCandidates
            guard _routeFetchEpoch == epoch else { return }
            guard let out = outbound.first, let back = returnRoutes.first else {
                showError("Couldn't build a round trip to that destination.")
                return
            }
            let roundTrip = mergedRoundTripRoute(outbound: out, returnLeg: back)
            setAvailableRoutes([roundTrip])
            displayedRouteDestinationKey = destinationKey
            screenState = .routePreview
            resetRoutePreviewCamera()
            startRouteEnrichmentPolling(for: [roundTrip], origin: origin, destination: origin, epoch: epoch)
            refreshExactPolylineRouteData(
                routes: [roundTrip],
                origin: origin,
                destination: destination,
                epoch: epoch
            )
        } catch {
            guard _routeFetchEpoch == epoch else { return }
            showError("Couldn't load the round trip — check your connection and try again.")
        }
    }

    private func mergedRoundTripRoute(outbound: Route, returnLeg: Route) -> Route {
        var mergedCoords = outbound.polylineCoords
        if let firstReturn = returnLeg.polylineCoords.first,
           let lastOutbound = mergedCoords.last,
           firstReturn.latitude == lastOutbound.latitude,
           firstReturn.longitude == lastOutbound.longitude {
            mergedCoords.append(contentsOf: returnLeg.polylineCoords.dropFirst())
        } else {
            mergedCoords.append(contentsOf: returnLeg.polylineCoords)
        }

        var route = Route(
            id: UUID(),
            type: outbound.type == .fastest ? returnLeg.type : outbound.type,
            polylineCoords: mergedCoords,
            durationMinutes: outbound.durationMinutes + returnLeg.durationMinutes,
            distanceMiles: outbound.distanceMiles + returnLeg.distanceMiles,
            shadeScore: weightedAverage(
                outbound.shadeScore,
                outbound.distanceMiles,
                returnLeg.shadeScore,
                returnLeg.distanceMiles
            ),
            aqiScore: weightedAverage(outbound.aqiScore, outbound.distanceMiles, returnLeg.aqiScore, returnLeg.distanceMiles),
            noiseScore: weightedAverage(outbound.noiseScore, outbound.distanceMiles, returnLeg.noiseScore, returnLeg.distanceMiles),
            greenScore: weightedAverage(outbound.greenScore, outbound.distanceMiles, returnLeg.greenScore, returnLeg.distanceMiles),
            safetyScore: weightedAverage(outbound.safetyScore, outbound.distanceMiles, returnLeg.safetyScore, returnLeg.distanceMiles),
            safetyDataAvailable: outbound.safetyDataAvailable || returnLeg.safetyDataAvailable,
            isRecommended: true
        )
        route.name = "Round Trip"
        route.mainStreets = Array((outbound.mainStreets + returnLeg.mainStreets).prefix(4))
        route.viaNames = Array((outbound.viaNames + returnLeg.viaNames).prefix(4))
        route.elevationGainFt = outbound.elevationGainFt + returnLeg.elevationGainFt
        route.elevationLossFt = outbound.elevationLossFt + returnLeg.elevationLossFt
        route.steps = outbound.steps + returnLeg.steps
        route.stepSegments = outbound.stepSegments + returnLeg.stepSegments
        route.shadeSegments = reindexedShadeSegments(outbound.shadeSegments + returnLeg.shadeSegments)
        route.shadeSummary = outbound.shadeSummary ?? returnLeg.shadeSummary
        route.shadeTier = outbound.shadeTier ?? returnLeg.shadeTier
        route.shadeSourceTop = outbound.shadeSourceTop ?? returnLeg.shadeSourceTop
        route.buildingShadowsIncluded = outbound.buildingShadowsIncluded || returnLeg.buildingShadowsIncluded
        route.shadeDataYear = outbound.shadeDataYear ?? returnLeg.shadeDataYear
        route.treeShadePct = weightedOptionalAverage(outbound.treeShadePct, outbound.distanceMiles, returnLeg.treeShadePct, returnLeg.distanceMiles)
        route.buildingShadePct = weightedOptionalAverage(outbound.buildingShadePct, outbound.distanceMiles, returnLeg.buildingShadePct, returnLeg.distanceMiles)
        route.combinedShadePct = weightedOptionalAverage(outbound.combinedShadePct, outbound.distanceMiles, returnLeg.combinedShadePct, returnLeg.distanceMiles)
        route.exposedPct = weightedOptionalAverage(outbound.exposedPct, outbound.distanceMiles, returnLeg.exposedPct, returnLeg.distanceMiles)
        route.elevationProfile = outbound.elevationProfile + returnLeg.elevationProfile
        route.microclimateScore = weightedAverage(outbound.microclimateScore, outbound.distanceMiles, returnLeg.microclimateScore, returnLeg.distanceMiles)
        route.coolCorridorPercent = weightedAverage(outbound.coolCorridorPercent, outbound.distanceMiles, returnLeg.coolCorridorPercent, returnLeg.distanceMiles)
        route.pollenIndex = max(outbound.pollenIndex, returnLeg.pollenIndex)
        route.pollenCategory = outbound.pollenIndex >= returnLeg.pollenIndex ? outbound.pollenCategory : returnLeg.pollenCategory
        route.airQualityLabel = outbound.airQualityLabel
        route.airQualitySource = outbound.airQualitySource
        route.bestDepartureLabel = roundTripDescription(for: route)
        route.shadeDataTier = outbound.shadeDataTier != "unknown" ? outbound.shadeDataTier : returnLeg.shadeDataTier
        route.shadeDataLabel = outbound.shadeDataLabel != "Shade data unavailable" ? outbound.shadeDataLabel : returnLeg.shadeDataLabel
        route.shadeCertified = outbound.shadeCertified || returnLeg.shadeCertified
        route.shadeSegmentColoringEnabled = outbound.shadeSegmentColoringEnabled || returnLeg.shadeSegmentColoringEnabled || !route.shadeSegments.isEmpty
        route.bikeInfraCoveragePercent = weightedAverage(outbound.bikeInfraCoveragePercent, outbound.distanceMiles, returnLeg.bikeInfraCoveragePercent, returnLeg.distanceMiles)
        route.protectedBikeCoveragePercent = weightedAverage(outbound.protectedBikeCoveragePercent, outbound.distanceMiles, returnLeg.protectedBikeCoveragePercent, returnLeg.distanceMiles)
        route.carFreeBikeCoveragePercent = weightedAverage(outbound.carFreeBikeCoveragePercent, outbound.distanceMiles, returnLeg.carFreeBikeCoveragePercent, returnLeg.distanceMiles)
        if outbound.routeComfortScore != nil || returnLeg.routeComfortScore != nil {
            route.routeComfortScore = Int(weightedAverage(Double(outbound.routeComfortScore ?? 0), outbound.distanceMiles, Double(returnLeg.routeComfortScore ?? 0), returnLeg.distanceMiles).rounded())
        }
        route.routeComfortLabel = "Round trip"
        route.routeComfortNudge = "Two-leg route returning to your start"
        return route
    }

    /// Builds a descriptive round-trip label, e.g.
    /// "2.4 mi round trip · via Piedmont Ave · 58% shaded" instead of "Out and back".
    private func roundTripDescription(for route: Route) -> String {
        var parts: [String] = []
        parts.append(String(format: "%.1f mi round trip", route.distanceMiles))
        let vias = (route.viaNames + route.mainStreets).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if let firstVia = vias.first {
            parts.append("via \(firstVia)")
        }
        if route.shadeScore > 0 {
            parts.append("\(Int(route.shadeScore.rounded()))% shaded")
        }
        return parts.joined(separator: " · ")
    }

    private func weightedAverage(_ a: Double, _ aWeight: Double, _ b: Double, _ bWeight: Double) -> Double {
        let total = max(0.0001, aWeight + bWeight)
        return ((a * aWeight) + (b * bWeight)) / total
    }

    private func weightedOptionalAverage(_ a: Double?, _ aWeight: Double, _ b: Double?, _ bWeight: Double) -> Double? {
        let pairs = [(a, aWeight), (b, bWeight)].compactMap { pair -> (Double, Double)? in
            let (value, weight) = pair
            guard let value else { return nil }
            return (value, weight)
        }
        guard !pairs.isEmpty else { return nil }
        let total = max(0.0001, pairs.map(\.1).reduce(0, +))
        return pairs.map { $0.0 * $0.1 }.reduce(0, +) / total
    }

    private func reindexedShadeSegments(_ segments: [RouteShadeSegment]) -> [RouteShadeSegment] {
        segments.enumerated().map { index, segment in
            var copy = segment
            copy.segmentIndex = index
            return copy
        }
    }

    private func routesWithInitialElevationStats(
        _ routes: [Route],
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) async -> [Route] {
        guard travelMode == .walking || travelMode == .bicycling else { return routes }
        guard routes.contains(where: routeNeedsInitialElevationStats) else { return routes }

        let mode = travelMode
        let intelligence = try? await BrightMapsAPI.fetchRouteIntelligence(
            from: origin,
            to: destination,
            mode: mode.googleMode,
            departureDate: departureDate,
            shadePreference: FeatureGate.isEnabled(.shadeRouting) ? backendShadePreference : 0,
            safetyPreference: backendSafetyPreference,
            maxGradePercent: routeMaxGradePercent,
            maxElevationGainFt: routeMaxElevationGainFt,
            avoidBusyIntersections: avoidBusyIntersections,
            avoidGravel: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidGravel : false,
            avoidSteepGrades: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidSteepGrades : false,
            restStopsEnabled: false,
            restStopIntervalMinutes: 30,
            bikeType: mode == .bicycling ? bikeAssistMode.rawValue : BikeAssistMode.pedal.rawValue,
            authToken: sessionToken
        )
        guard let intelligence, !intelligence.isEmpty else { return routes }

        var intelligenceBuckets = intelligence.reduce(into: [RouteType: [Route]]()) { result, route in
            result[route.type, default: []].append(route)
        }
        let merged = routes.enumerated().map { index, route in
            let typed = intelligenceBuckets[route.type]?.isEmpty == false
                ? intelligenceBuckets[route.type]?.removeFirst()
                : nil
            guard let match = typed ?? (index < intelligence.count ? intelligence[index] : nil) else { return route }
            return route.applyingRouteIntelligence(from: match)
        }
        return applyBikeAssistIfNeeded(to: merged)
    }

    private func routeNeedsInitialElevationStats(_ route: Route) -> Bool {
        !routeHasUsableElevation(route)
    }

    private func applyBikeAssistIfNeeded(to routes: [Route]) -> [Route] {
        guard travelMode == .bicycling else { return routes }
        return routes.map { route in
            var adjusted = route
            adjusted.durationMinutes = adjustedBikeDuration(for: route)
            if bikeAssistMode == .electric {
                adjusted.bestDepartureLabel = "Electric bike ETA"
            } else if bikeAssistMode == .scooter {
                adjusted.bestDepartureLabel = "E-scooter ETA"
            } else if adjusted.bestDepartureLabel == "Electric bike ETA" || adjusted.bestDepartureLabel == "E-bike ETA" {
                adjusted.bestDepartureLabel = "Pedal bike ETA"
            } else if adjusted.bestDepartureLabel == "E-scooter ETA" {
                adjusted.bestDepartureLabel = "Pedal bike ETA"
            }
            return adjusted
        }
    }

    private func repriceBikeRoutesForCurrentAssist() {
        let selectedID = selectedRoute?.id
        let repriced = routesRespectingShadeTier(applyBikeAssistIfNeeded(to: availableRoutes))
        availableRoutes = repriced
        if let selectedID,
           let selected = repriced.first(where: { $0.id == selectedID }) {
            selectRoute(selected, refreshExtras: false)
        } else if let selected = repriced.first(where: { $0.isRecommended }) ?? repriced.first {
            selectRoute(selected, refreshExtras: false)
        }
    }

    private func adjustedBikeDuration(for route: Route) -> Int {
        guard travelMode == .bicycling else { return route.durationMinutes }
        let miles = max(0.05, route.distanceMiles)
        let climbFeet = Double(max(0, route.elevationGainFt))
        switch bikeAssistMode {
        case .pedal:
            let movingMinutes = (miles / BikeAssistMode.pedal.cruisingMPH) * 60.0
            let climbMinutes = (climbFeet / 2600.0) * 60.0
            let urbanStopMinutes = min(5.0, max(0.55, miles * 0.62))
            return max(1, Int((movingMinutes + climbMinutes + urbanStopMinutes).rounded()))
        case .electric:
            let movingMinutes = (miles / BikeAssistMode.electric.cruisingMPH) * 60.0
            let climbMinutes = (climbFeet / 5200.0) * 60.0
            let urbanStopMinutes = min(3.0, max(0.35, miles * 0.38))
            return max(1, Int((movingMinutes + climbMinutes + urbanStopMinutes).rounded()))
        case .scooter:
            let movingMinutes = (miles / BikeAssistMode.scooter.cruisingMPH) * 60.0
            let climbMinutes = (climbFeet / 6800.0) * 60.0
            let urbanStopMinutes = min(3.5, max(0.4, miles * 0.42))
            return max(1, Int((movingMinutes + climbMinutes + urbanStopMinutes).rounded()))
        }
    }

    var selectedRouteNeedsIntelligence: Bool {
        guard travelMode == .walking || travelMode == .bicycling,
              let selectedRoute else { return false }
        if routeIntelligenceCompletedRouteIDs.contains(selectedRoute.id) { return false }
        return routeNeedsIntelligence(selectedRoute)
    }

    private var routesNeedIntelligence: Bool {
        guard travelMode == .walking || travelMode == .bicycling else { return false }
        return availableRoutes.contains(where: routeNeedsIntelligence)
    }

    private func routeNeedsIntelligence(_ route: Route) -> Bool {
        if routeIntelligenceCompletedRouteIDs.contains(route.id) { return false }
        if route.enrichmentState == .complete { return false }
        if (route.enrichmentState == .pending || route.enrichmentState == .enriching),
           let backendRouteID = route.backendRouteID,
           routeEnrichmentTasks[backendRouteID] != nil {
            return false
        }
        let needsElevation = !routeHasUsableElevation(route)
        let hasNotTriedShade = !route.hasResolvedShadeIntelligence
        let needsClassifications = route.classifications.isEmpty
            && !route.classificationDegraded
        return needsElevation || hasNotTriedShade || needsClassifications
    }

    private func routeHasLoadedIntelligence(_ route: Route) -> Bool {
        let hasElevation = route.enrichmentState == .complete || routeHasUsableElevation(route)
        let shadeResolved = route.hasResolvedShadeIntelligence
        let classificationsResolved = !route.classifications.isEmpty
            || route.classificationDegraded
        return hasElevation && shadeResolved && classificationsResolved
    }

    private func routeHasUsableElevation(_ route: Route) -> Bool {
        route.elevationProfile.count >= 2
            || route.elevationGainFt > 0
            || route.elevationLossFt > 0
    }

    func loadRouteIntelligenceForCurrentSelection() async -> Bool {
        guard routesNeedIntelligence else { return true }
        let origin = routeOrigin() ?? selectedRoute?.polylineCoords.first
        let destination = selectedDestination?.coordinate ?? selectedRoute?.polylineCoords.last
        guard let origin, let destination else {
            showError("Select a route before loading route intelligence.")
            return false
        }

        routeIntelligenceTask?.cancel()
        let epoch = _routeFetchEpoch
        let loaded = await fetchAndMergeRouteIntelligence(
            origin: origin,
            destination: destination,
            epoch: epoch,
            requireEpochMatch: false,
            showErrorOnFailure: true
        )
        if let selectedRoute, routeHasLoadedIntelligence(selectedRoute) {
            routeIntelligenceCompletedRouteIDs.insert(selectedRoute.id)
        }
        return loaded
    }

    private func refreshRouteIntelligenceIfNeeded(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        epoch: Int
    ) {
        guard travelMode == .walking || travelMode == .bicycling else { return }
        guard routesNeedIntelligence else { return }

        routeIntelligenceTask?.cancel()
        routeIntelligenceTask = Task {
            _ = await self.fetchAndMergeRouteIntelligence(
                origin: origin,
                destination: destination,
                epoch: epoch,
                requireEpochMatch: true,
                showErrorOnFailure: false
            )
        }
    }

    private func fetchAndMergeRouteIntelligence(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        epoch: Int,
        requireEpochMatch: Bool,
        showErrorOnFailure: Bool
    ) async -> Bool {
        guard travelMode == .walking || travelMode == .bicycling else { return true }
        guard routesNeedIntelligence else { return true }

        routeIntelligenceLoadID += 1
        let loadID = routeIntelligenceLoadID
        isRouteIntelligenceLoading = true
        defer {
            if routeIntelligenceLoadID == loadID {
                isRouteIntelligenceLoading = false
            }
        }

        let mode = travelMode
        let departure = departureDate
        let shadePreference = backendShadePreference
        let safetyPreference = backendSafetyPreference
        let token = sessionToken
        let destinationKey = roundedRouteCoordinate(destination)
        let bikeType = mode == .bicycling ? bikeAssistMode.rawValue : BikeAssistMode.pedal.rawValue
        let maxGrade = routeMaxGradePercent
        let maxElevationGain = routeMaxElevationGainFt
        let avoidBusy = avoidBusyIntersections
        let avoidGravelPref = FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidGravel : false
        let avoidSteepGradesPref = FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidSteepGrades : false
        let requestKey = IntelligenceRequestKey(
            origin: roundedRouteCoordinate(origin),
            destination: roundedRouteCoordinate(destination),
            mode: mode.googleMode,
            preferencesFingerprint: [
                departureCacheBucket(),
                "\(Int(shadePreference * 100))",
                "\(Int(safetyPreference * 100))",
                "\(maxGrade)",
                "\(maxElevationGain)",
                "\(avoidBusy ? 1 : 0)",
                "\(avoidGravelPref ? 1 : 0)",
                "\(avoidSteepGradesPref ? 1 : 0)",
                "norest",
                bikeType
            ].joined(separator: ":")
        )

        do {
            let result = try await RouteIntelligenceCoordinator.shared.request(for: requestKey) {
                let routes = try await BrightMapsAPI.fetchRouteIntelligence(
                    from: origin,
                    to: destination,
                    mode: mode.googleMode,
                    departureDate: departure,
                    shadePreference: FeatureGate.isEnabled(.shadeRouting) ? shadePreference : 0,
                    safetyPreference: safetyPreference,
                    maxGradePercent: maxGrade,
                    maxElevationGainFt: maxElevationGain,
                    avoidBusyIntersections: avoidBusy,
                    avoidGravel: avoidGravelPref,
                    avoidSteepGrades: avoidSteepGradesPref,
                    restStopsEnabled: false,
                    restStopIntervalMinutes: 30,
                    bikeType: bikeType,
                    authToken: token
                )
                return RouteIntelligenceResult(routes: routes)
            }
            let intelligence = result.routes
            guard !Task.isCancelled,
                  routeIntelligenceLoadID == loadID,
                  (!requireEpochMatch || _routeFetchEpoch == epoch),
                  travelMode == mode,
                  displayedRouteDestinationKey == nil || displayedRouteDestinationKey == destinationKey,
                  !intelligence.isEmpty else { return false }

            mergeRouteIntelligence(intelligence, origin: origin, destination: destination)
            startRouteEnrichmentPolling(
                for: availableRoutes,
                origin: origin,
                destination: destination,
                epoch: _routeFetchEpoch
            )
            routeIntelligenceCompletedRouteIDs.formUnion(
                availableRoutes.filter(routeHasLoadedIntelligence).map(\.id)
            )
            return true
        } catch {
            if showErrorOnFailure && !Task.isCancelled {
                showError("Couldn't load route intelligence — check your connection and try again.")
            }
            return false
        }
    }

    private func mergeRouteIntelligence(
        _ intelligenceRoutes: [Route],
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) {
        var intelligenceBuckets = intelligenceRoutes.reduce(into: [RouteType: [Route]]()) { result, route in
            result[route.type, default: []].append(route)
        }
        let selectedID = selectedRoute?.id
        let mergedRoutes = availableRoutes.enumerated().map { index, route in
            let typed = intelligenceBuckets[route.type]?.isEmpty == false
                ? intelligenceBuckets[route.type]?.removeFirst()
                : nil
            let intelligence = typed ?? (index < intelligenceRoutes.count ? intelligenceRoutes[index] : nil)
            guard let intelligence else { return route }
            return route.applyingRouteIntelligence(from: intelligence)
        }
        let reusable = applyExactPolylineRouteDataReuse(to: mergedRoutes)
        let displayRoutes = namedRoutes(routesRespectingShadeTier(applyBikeAssistIfNeeded(to: reusable.routes)))

        availableRoutes = displayRoutes
        if let selectedID,
           let selected = displayRoutes.first(where: { $0.id == selectedID }) {
            selectRoute(selected, refreshExtras: false)
        } else if let selected = displayRoutes.first(where: { $0.isRecommended }) ?? displayRoutes.first {
            selectRoute(selected, refreshExtras: false)
        }
        cacheRoutes(displayRoutes, origin: origin, destination: destination)
        if reusable.didApply {
            routePolylineRefreshNonce += 1
        }
    }

    private func startRouteEnrichmentPolling(
        for routes: [Route],
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        epoch: Int
    ) {
        for route in routes {
            guard route.enrichmentState != .complete,
                  let routeID = route.backendRouteID,
                  routeEnrichmentTasks[routeID] == nil else { continue }

            routeEnrichmentTasks[routeID] = Task {
                await self.pollRouteEnrichment(
                    routeID: routeID,
                    origin: origin,
                    destination: destination,
                    epoch: epoch
                )
            }
        }
    }

    private func pollRouteEnrichment(
        routeID: String,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        epoch: Int
    ) async {
        defer {
            routeEnrichmentTasks[routeID] = nil
            longRunningEnrichmentRouteIDs.remove(routeID)
        }

        var delay: UInt64 = 0
        var elapsedNanoseconds: UInt64 = 0
        let longRunningThresholdNanoseconds: UInt64 = 45_000_000_000  // 45s
        // Long routes can need substantially more raster/elevation work, and a
        // route through a large city's first-ever pedestrian-graph load can
        // take 5-7 minutes (measured directly against production for LA,
        // Chicago, and NYC) rather than the few seconds this normally takes.
        // ~85 iterations at up to an 8s cap covers roughly 9.5 minutes, with
        // headroom above the worst measured cold-load time — the previous
        // 24-iteration cap (~2.7 minutes) gave up well before a cold load
        // could ever finish, silently leaving the route with no shade data.
        for _ in 0..<85 {
            guard !Task.isCancelled, _routeFetchEpoch == epoch else { return }
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                elapsedNanoseconds += delay
                if elapsedNanoseconds >= longRunningThresholdNanoseconds {
                    longRunningEnrichmentRouteIDs.insert(routeID)
                }
            }
            guard !Task.isCancelled, _routeFetchEpoch == epoch else { return }

            if let enriched = try? await BrightMapsAPI.fetchRouteEnrichment(
                routeID: routeID,
                authToken: sessionToken
            ) {
                #if DEBUG
                print("[ShadeDebug] pollRouteEnrichment routeID=\(routeID) state=\(enriched.enrichmentState) segCount=\(enriched.shadeSegments.count) shadeScore=\(enriched.shadeScore) shadeDataTier=\(enriched.shadeDataTier)")
                #endif
                mergeRouteEnrichment(
                    enriched,
                    routeID: routeID,
                    origin: origin,
                    destination: destination
                )
                if enriched.enrichmentState == .complete {
                    // The backend can mark a route "complete" before its
                    // elevation fetch specifically has resolved — elevation
                    // runs on a shorter internal timeout than the rest of
                    // enrichment and can finish a moment later, at which point
                    // the server upgrades its cached placeholder in place.
                    // Stopping here unconditionally meant we'd never poll
                    // again to pick up that correction, permanently freezing
                    // the route at 0ft gain/loss. A still-placeholder profile
                    // is exactly 2 synthesized points ([0, net]); real data
                    // (even from a genuinely flat route) comes back with the
                    // full sampled point count, so this doesn't cause
                    // unnecessary extra polling for routes that are honestly flat.
                    let elevationStillPlaceholder = enriched.elevationGainFt == 0
                        && enriched.elevationLossFt == 0
                        && enriched.elevationProfile.count <= 2
                    if !elevationStillPlaceholder {
                        return
                    }
                }
            } else {
                #if DEBUG
                print("[ShadeDebug] pollRouteEnrichment routeID=\(routeID) fetchRouteEnrichment returned nil/threw")
                #endif
            }
            delay = delay == 0 ? 750_000_000 : min(8_000_000_000, delay * 2)
        }
    }

    private func markRouteEnrichmentResolved(
        routeID: String,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) {
        let selectedID = selectedRoute?.id
        var didUpdate = false
        let displayRoutes = availableRoutes.map { route in
            guard route.backendRouteID == routeID else { return route }
            var resolved = route
            resolved.enrichmentState = .complete
            resolved.classificationDegraded = resolved.classifications.isEmpty
            resolved.analysisUpdatedAt = Date()
            didUpdate = true
            return resolved
        }
        guard didUpdate else { return }

        let tierRoutes = routesRespectingShadeTier(displayRoutes)
        availableRoutes = tierRoutes
        if let selectedID,
           let selected = tierRoutes.first(where: { $0.id == selectedID }) {
            selectRoute(selected, refreshExtras: false)
        }
        routeIntelligenceCompletedRouteIDs.formUnion(
            tierRoutes.filter { $0.backendRouteID == routeID }.map(\.id)
        )
        cacheRoutes(tierRoutes, origin: origin, destination: destination)
    }

    private func mergeRouteEnrichment(
        _ enrichment: Route,
        routeID: String,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) {
        let selectedID = selectedRoute?.id
        var didMerge = false
        let mergedRoutes = availableRoutes.map { route in
            guard route.backendRouteID == routeID else { return route }
            var merged: Route
            if enrichment.enrichmentState == .complete {
                merged = route.applyingRouteIntelligence(from: enrichment)
                merged.enrichmentState = .complete
            } else {
                merged = route.applyingRouteIntelligence(from: enrichment)
                merged.backendRouteID = enrichment.backendRouteID ?? route.backendRouteID
                merged.enrichmentState = .enriching
                merged.analysisUpdatedAt = Date()
            }
            didMerge = true
            return merged
        }
        guard didMerge else { return }

        let reusable = applyExactPolylineRouteDataReuse(to: mergedRoutes)
        #if DEBUG
        print("[ShadeDebug] mergeRouteEnrichment routeID=\(routeID) enrichmentState=\(enrichment.enrichmentState) incomingSegCount=\(enrichment.shadeSegments.count) incomingShadeTier=\(enrichment.shadeTier ?? "nil") incomingShadeScore=\(enrichment.shadeScore) mergedSegCounts=\(mergedRoutes.map(\.shadeSegments.count)) mergedShadeTiers=\(mergedRoutes.map { $0.shadeTier ?? "nil" }) postReuseSegCounts=\(reusable.routes.map(\.shadeSegments.count)) postReuseShadeTiers=\(reusable.routes.map { $0.shadeTier ?? "nil" }) postReuseScores=\(reusable.routes.map(\.shadeScore)) didApply=\(reusable.didApply)")
        #endif
        let shouldRefreshRoutePolylines = FeatureGate.isEnabled(.shadeRouting) && (!enrichment.shadeSegments.isEmpty || reusable.didApply)
        let displayRoutes = namedRoutes(routesRespectingShadeTier(applyBikeAssistIfNeeded(to: reusable.routes)))
        availableRoutes = displayRoutes
        if let selectedID,
           let selected = displayRoutes.first(where: { $0.id == selectedID }) {
            selectRoute(selected, refreshExtras: false)
        } else if let selected = displayRoutes.first(where: { $0.isRecommended }) ?? displayRoutes.first {
            selectRoute(selected, refreshExtras: false)
        }
        if shouldRefreshRoutePolylines {
            routePolylineRefreshNonce += 1
        }
        routeIntelligenceCompletedRouteIDs.formUnion(
            displayRoutes.filter(routeHasLoadedIntelligence).map(\.id)
        )
        cacheRoutes(displayRoutes, origin: origin, destination: destination)
    }

    private func cancelRouteEnrichmentPolling() {
        routeEnrichmentTasks.values.forEach { $0.cancel() }
        routeEnrichmentTasks.removeAll()
    }

    private var backendShadePreference: Double {
        guard travelMode == .walking || travelMode == .bicycling else { return 0.25 }
        if isNightMode { return 0.05 }
        let priorities = walkingPriorities
        if priorities.contains(.stayingCool) || priorities.contains(.avoidingSunburn) || priorities.contains(.denseTreeCanopy) {
            return 0.86
        }
        return 0.48
    }

    private var backendSafetyPreference: Double {
        guard travelMode == .walking || travelMode == .bicycling else { return 0.35 }
        let priorities = walkingPriorities
        if isNightMode || priorities.contains(.avoidingCrime) {
            return 0.86
        }
        if avoidHighCrimeAreas {
            return 0.78
        }
        return 0.46
    }

    // MARK: - Adaptive rerouting
    /// Fetches a fresh route from the user's current GPS location to the active destination.
    /// Called automatically by NavigationSimulator when off-route is detected.
    func rerouteFromCurrentLocation() async {
        guard let dest = selectedDestination,
              let loc = userLocation else { return }
        isRecalculating = true
        do {
            let routes = try await BrightMapsAPI.fetchRoutes(
                from: loc, to: dest.coordinate,
                mode: travelMode.googleMode,
                waypoint: tripWaypoint?.coordinate,
                avoidHighways: avoidHighways, avoidTolls: avoidTolls, avoidFerries: avoidFerries,
                departureDate: departureDate,
                shadePreference: FeatureGate.isEnabled(.shadeRouting) ? backendShadePreference : 0,
                safetyPreference: backendSafetyPreference,
                maxGradePercent: routeMaxGradePercent,
                maxElevationGainFt: routeMaxElevationGainFt,
                avoidBusyIntersections: avoidBusyIntersections,
                avoidGravel: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidGravel : false,
                avoidSteepGrades: FeatureGate.isEnabled(.pathQualityAvoidancePreferences) ? avoidSteepGrades : false,
                restStopsEnabled: false,
                restStopIntervalMinutes: 30,
                bikeType: travelMode == .bicycling ? bikeAssistMode.rawValue : BikeAssistMode.pedal.rawValue,
                authToken: sessionToken
            )
            isRecalculating = false
            let displayRoutes = applyBikeAssistIfNeeded(to: routes)
            guard let newRoute = displayRoutes.first(where: { $0.isRecommended }) ?? displayRoutes.first else { return }
            setAvailableRoutes(displayRoutes, selectRecommended: false)
            selectRoute(newRoute)
        } catch {
            isRecalculating = false
            // Fail silently — don't disrupt the navigation HUD with an error toast
        }
    }

    func startLiveNavigation(mode: String, segments: [NavSegmentScore] = []) {
        guard let destination = selectedDestination?.coordinate else { return }
        guard let origin = customOrigin?.coordinate
            ?? selectedRoute?.polylineCoords.first
            ?? activeRouteSteps.first?.coordinate
            ?? userLocation else {
            showError("Waiting for your current location before starting live navigation.")
            return
        }
        let sessionSegments = segments.isEmpty ? buildLiveNavigationSegments() : segments

        guard !sessionSegments.isEmpty else { return }

        Task { @MainActor in
            do {
                let sid = try await navWebSocketClient.startSession(
                    origin: origin,
                    destination: destination,
                    mode: mode,
                    routeID: selectedRoute?.backendRouteID ?? selectedRoute?.id.uuidString,
                    segments: sessionSegments,
                    preferences: liveNavigationPreferences()
                )
                liveNavSessionId = sid
            } catch {
                // WebSocket unavailable — silent fail, use local navigation
            }
        }
    }

    func restartLiveNavigationSession() {
        stopLiveNavigation()
        startLiveNavigation(mode: travelMode.liveNavMode, segments: buildLiveNavigationSegments())
    }

    func sendLiveNavigationPosition(_ location: CLLocation) {
        guard liveNavSessionId != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLiveNavPositionSentAt) >= liveNavSendInterval else { return }
        lastLiveNavPositionSentAt = now
        Task {
            await navWebSocketClient.sendPosition(location)
        }
    }

    func acceptLiveRerouteProposal() async {
        pendingRerouteProposal = nil
        await navWebSocketClient.acceptReroute()
        await rerouteFromCurrentLocation()
    }

    func stopLiveNavigation() {
        navWebSocketClient.disconnect()
        liveNavSessionId = nil
        liveAlerts = []
        liveSegmentIndex = 0
        liveComfortScore = 80
        pendingRerouteProposal = nil
        liveDistanceToDestinationMeters = nil
        liveRouteProgress = 0
        isLiveNavConnected = false
        lastLiveNavPositionSentAt = .distantPast
    }

    private func bindLiveNavigation() {
        guard liveNavCancellables.isEmpty else { return }

        navWebSocketClient.$currentComfortScore
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.liveComfortScore = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$activeAlerts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.liveAlerts = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$currentSegmentIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.liveSegmentIndex = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$rerouteProposal
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.pendingRerouteProposal = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$distanceToDestinationMeters
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.liveDistanceToDestinationMeters = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$routeProgress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.liveRouteProgress = $0 }
            .store(in: &liveNavCancellables)

        navWebSocketClient.$connectionState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.isLiveNavConnected = (state == .connected)
            }
            .store(in: &liveNavCancellables)
    }

    private func liveNavigationPreferences() -> NavRoutePreferences {
        switch travelMode {
        case .walking:
            return NavRoutePreferences(
                shadeWeight: 0.72,
                aqiWeight: 0.28,
                noiseWeight: 0.22,
                greenWeight: 0.36,
                stressWeight: 0.0,
                thermalWeight: 0.0,
                effortWeight: 0.0
            )
        case .bicycling:
            return NavRoutePreferences(
                shadeWeight: 0.58,
                aqiWeight: 0.34,
                noiseWeight: 0.22,
                greenWeight: 0.28,
                stressWeight: 0.0,
                thermalWeight: 0.0,
                effortWeight: 0.48
            )
        case .transit:
            return NavRoutePreferences(
                shadeWeight: 0.18,
                aqiWeight: 0.40,
                noiseWeight: 0.30,
                greenWeight: 0.30,
                stressWeight: 0.0,
                thermalWeight: 0.0,
                effortWeight: 0.0
            )
        }
    }

    private func buildLiveNavigationSegments() -> [NavSegmentScore] {
        activeRouteSteps.enumerated().map { index, step in
            let coords = step.polylineCoords.isEmpty ? [step.coordinate] : step.polylineCoords
            return NavSegmentScore(
                segmentId: "step-\(index)-\(step.id.uuidString)",
                distanceM: Double(max(1, step.distanceMeters)),
                durationS: Double(max(1, step.durationSeconds)),
                scores: step.segmentScores,
                dominantScore: dominantMetric(for: step.segmentScores, step: step),
                geometry: coords.map(NavLatLng.init),
                instruction: step.instruction
            )
        }
    }

    private func dominantMetric(for scores: [String: Double], step: RouteStep) -> String {
        let keys: [String]
        switch resolvedMode(for: step) {
        case "walk":
            keys = ["shade", "green", "aqi", "noise"]
        case "cycle":
            keys = ["shade", "infrastructure", "effort", "green"]
        default:
            keys = ["green", "aqi", "noise"]
        }

        return keys.max { lhs, rhs in
            normalizedScore(scores[lhs] ?? 0) < normalizedScore(scores[rhs] ?? 0)
        } ?? "green"
    }

    private func enrichSteps(_ steps: [RouteStep], for route: Route) -> [RouteStep] {
        let scoreMap = steps.enumerated().map { index, step in
            buildSegmentScores(for: step, route: route, index: index, totalSteps: max(steps.count, 1))
        }

        return steps.enumerated().map { index, step in
            var enriched = step
            var scores = scoreMap[index]
            let nextScores = index + 1 < scoreMap.count ? scoreMap[index + 1] : scores
            let nextMode = index + 1 < steps.count ? resolvedMode(for: steps[index + 1]) : resolvedMode(for: step)

            scores["current_shade_pct"] = normalizedScore(scores["shade"] ?? 0) * 100
            scores["next_shade_pct"] = normalizedScore(nextScores["shade"] ?? 0) * 100
            if let canopy = nextScores["canopy_shade_pct"] ?? nextScores["canopy"] {
                scores["next_canopy_shade_pct"] = normalizedScore(canopy) * 100
            }
            if let building = nextScores["building_shade_pct"] ?? nextScores["building_shade"] {
                scores["next_building_shade_pct"] = normalizedScore(building) * 100
            }

            enriched.segmentScores = scores
            enriched.isShaded = normalizedScore(scores["shade"] ?? 0) >= 0.58
            enriched.isSafeZone = route.safetyDataAvailable && normalizedScore(route.safetyScore / 100) >= 0.68
            enriched.upcomingComfortScore = localComfortScore(for: nextScores, mode: nextMode)
            enriched.comfortNote = comfortNote(for: route, step: step, nextScores: nextScores, nextMode: nextMode)
            return enriched
        }
    }

    private func buildSegmentScores(
        for step: RouteStep,
        route: Route,
        index: Int,
        totalSteps: Int
    ) -> [String: Double] {
        let stepMode = resolvedMode(for: step)
        let progress = totalSteps <= 1 ? 0.0 : Double(index) / Double(totalSteps - 1)
        let swing = sin(Double(index + 1) * 1.17) * 0.08
        let shadeBase = routeShadeFraction(route: route, index: index, totalSteps: totalSteps)
        let greenBase = normalizedScore(route.greenScore / 100)
        let aqiPenalty = normalizedScore(route.aqiScore / 100)
        let noisePenalty = normalizedScore(route.noiseScore / 100)
        let safetyBase = route.safetyDataAvailable ? normalizedScore(route.safetyScore / 100) : 0.5

        func clamp(_ value: Double) -> Double {
            min(1.0, max(0.0, value))
        }

        switch stepMode {
        case "walk":
            let shade = clamp(shadeBase + swing + (route.type == .shadiest ? 0.10 : route.type == .fastest ? -0.10 : 0.02))
            let green = clamp(greenBase + swing * 0.45)
            let aqi = clamp(aqiPenalty - swing * 0.18)
            let noise = clamp(noisePenalty - swing * 0.15 + (route.type == .fastest ? 0.08 : 0.0))
            return [
                "shade": shade,
                "green": green,
                "aqi": aqi,
                "noise": noise,
                "safety": safetyBase,
            ]

        case "cycle":
            let shade = clamp(shadeBase + swing + 0.06)
            let green = clamp(greenBase + swing * 0.30)
            let effort = clamp((Double(route.elevationGainFt) / 260.0) + max(0.0, progress - 0.35) * 0.22 - greenBase * 0.12)
            let infrastructure = clamp(step.distanceMeters % 7 == 0 ? 0.46 : 0.82)
            return [
                "shade": shade,
                "green": green,
                "aqi": aqiPenalty,
                "noise": noisePenalty,
                "effort": effort,
                "infrastructure": infrastructure,
            ]

        default:
            if step.travelMode == "walking" {
                return [
                    "shade": clamp(shadeBase + swing * 0.6),
                    "green": clamp(greenBase + swing * 0.3),
                    "aqi": clamp(aqiPenalty - swing * 0.15),
                    "noise": clamp(noisePenalty - swing * 0.12),
                ]
            }
            return [
                "aqi": clamp(aqiPenalty * 0.55),
                "noise": clamp(noisePenalty * 0.50),
                "green": clamp(greenBase * 0.60 + 0.20),
            ]
        }
    }

    private func comfortNote(
        for route: Route,
        step: RouteStep,
        nextScores: [String: Double],
        nextMode: String
    ) -> String? {
        switch nextMode {
        case "walk":
            let shade = normalizedScore(nextScores["shade"] ?? 0)
            let noise = normalizedScore(nextScores["noise"] ?? 0)
            let aqi = normalizedScore(nextScores["aqi"] ?? 0)
            let green = normalizedScore(nextScores["green"] ?? 0)
            if shade >= 0.72 { return "Shaded block continues after this turn" }
            if shade <= 0.30 { return "Sunny stretch ahead after this turn" }
            if noise >= 0.62 { return "Busy crossing ahead — stay alert" }
            if aqi >= 0.58 { return "Air quality dips slightly ahead" }
            if green >= 0.78 { return "Greener block ahead" }
            return nil

        case "cycle":
            let effort = normalizedScore(nextScores["effort"] ?? 0)
            let infra = normalizedScore(nextScores["infrastructure"] ?? 0)
            let shade = normalizedScore(nextScores["shade"] ?? 0)
            if effort >= 0.62 { return "Climb ahead — prepare to shift down" }
            if infra >= 0.80 { return "Protected bike space continues ahead" }
            if shade >= 0.70 { return "Shaded riding stretch ahead" }
            return nil

        default:
            if step.travelMode == "walking" {
                return "Walk to the next stop"
            }
            if let line = step.transitLineName, let stops = step.transitNumStops {
                return "Stay on \(line) for \(stops) stop\(stops == 1 ? "" : "s")"
            }
            return nil
        }
    }

    private func localComfortScore(for scores: [String: Double], mode: String) -> Double {
        let shade = normalizedScore(scores["shade"] ?? 0)
        let green = normalizedScore(scores["green"] ?? 0)
        let aqi = normalizedScore(scores["aqi"] ?? 0)
        let noise = normalizedScore(scores["noise"] ?? 0)
        let effort = normalizedScore(scores["effort"] ?? 0)

        let raw: Double
        switch mode {
        case "walk":
            raw = 0.35 * shade + 0.25 * (1.0 - aqi) + 0.20 * (1.0 - noise) + 0.20 * green
        case "cycle":
            raw = 0.30 * shade + 0.25 * (1.0 - aqi) + 0.15 * (1.0 - noise) + 0.20 * (1.0 - effort) + 0.10 * green
        default:
            raw = 0.40 * (1.0 - aqi) + 0.30 * (1.0 - noise) + 0.30 * green
        }
        return round(min(1.0, max(0.0, raw)) * 100)
    }

    private func resolvedMode(for step: RouteStep) -> String {
        switch travelMode {
        case .walking:
            return "walk"
        case .bicycling:
            return "cycle"
        case .transit:
            return step.travelMode == "walking" ? "walk" : "transit"
        }
    }

    private func normalizedScore(_ value: Double) -> Double {
        let normalized = value > 1 ? value / 100.0 : value
        return min(1.0, max(0.0, normalized))
    }

    private func enrichRouteForComfort(_ route: Route) -> Route {
        var enriched = route
        let startTime = departureDate ?? Date()
        let preferences = routePreferences(for: travelMode, startTime: startTime)

        enriched.preferences = preferences
        enriched.analysisStartTime = startTime
        enriched.analysisUpdatedAt = Date()
        enriched.shadeSegments = route.shadeSegments
        enriched.elevationProfile = route.elevationProfile
        enriched.elevationLossFt = route.elevationLossFt
        enriched.comfortScore = buildRouteComfortScore(
            for: enriched,
            preferences: preferences,
            weather: weatherData,
            startTime: startTime,
            includeShade: FeatureGate.isEnabled(.shadeRouting)
        )

        return enriched
    }

    private func namedRoutes(_ routes: [Route]) -> [Route] {
        if travelMode == .bicycling {
            return namedBikeRoutes(routes)
        }
        if travelMode == .walking {
            return namedWalkRoutes(routes)
        }

        let fallbackNames: [TravelMode: [String]] = [
            .walking: FeatureGate.isEnabled(.shadeRouting)
                ? ["Direct Walk", "Canopy Walk", "Shade Route", "Quiet Walk"]
                : ["Direct Walk", "Green Walk", "Quiet Walk", "Easy Walk"],
            .bicycling: ["Direct Ride", "Greenway Ride", "Calm Streets", "Easy Ride"],
            .transit: ["Fastest Transit", "Fewest Transfers", "Direct Transit", "Easy Transfer"]
        ]
        var usedNames: Set<String> = []

        return routes.enumerated().map { index, route in
            var named = route
            var candidate = route.displayName(for: travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting))
            let lowerCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if usedNames.contains(lowerCandidate),
               let fallbacks = fallbackNames[travelMode],
               index < fallbacks.count {
                candidate = fallbacks[index]
            }
            var unique = candidate
            var suffix = 2
            while usedNames.contains(unique.lowercased()) {
                unique = "\(candidate) \(suffix)"
                suffix += 1
            }
            usedNames.insert(unique.lowercased())
            named.name = unique
            return named
        }
    }

    private func namedWalkRoutes(_ routes: [Route]) -> [Route] {
        guard !routes.isEmpty else { return [] }
        let indexed = Array(routes.enumerated())
        let canShowShade = FeatureGate.isEnabled(.shadeRouting)
        let directIndex = indexed.min { lhs, rhs in
            bikeDirectnessScore(lhs.element) < bikeDirectnessScore(rhs.element)
        }?.offset
        // Pick the shade winner from ALL routes, not just the ones that
        // didn't already win "direct" — excluding directIndex here meant
        // a route that was genuinely the most shaded (even the most direct
        // one) could never be labeled "Shade Walk", so a less-shaded
        // runner-up got the label instead while the actually-shadiest route
        // sat there called "Direct Walk".
        let shadeIndex = canShowShade
            ? indexed
                .max { lhs, rhs in
                    let lhsScore = lhs.element.shadeScore * 0.7 + lhs.element.greenScore * 0.3
                    let rhsScore = rhs.element.shadeScore * 0.7 + rhs.element.greenScore * 0.3
                    return lhsScore < rhsScore
                }?.offset
            : nil
        let calmIndex = indexed
            .filter { $0.offset != directIndex && $0.offset != shadeIndex }
            .max { lhs, rhs in
                (lhs.element.safetyScore - lhs.element.noiseScore * 0.2) < (rhs.element.safetyScore - rhs.element.noiseScore * 0.2)
            }?.offset

        // Assign shade first so the actual shade winner always gets credit;
        // only give "Direct Walk" to directIndex if some OTHER route won
        // shade — if the same route wins both, it keeps the more
        // distinguishing "Shade Walk" label and the fallback name list
        // covers "Direct Walk" for whichever route needs it.
        var assigned: [Int: String] = [:]
        if let shadeIndex { assigned[shadeIndex] = routes[shadeIndex].greenScore >= routes[shadeIndex].shadeScore ? "Canopy Walk" : "Shade Walk" }
        if let directIndex, directIndex != shadeIndex { assigned[directIndex] = "Direct Walk" }
        if let calmIndex { assigned[calmIndex] = "Quiet Walk" }

        let fallbacks = canShowShade
            ? ["Direct Walk", "Canopy Walk", "Shade Walk", "Quiet Walk", "Easy Walk"]
            : ["Direct Walk", "Green Walk", "Quiet Walk", "Easy Walk", "Balanced Walk"]
        return applyUniqueNames(to: routes, assigned: assigned, fallbacks: fallbacks)
    }

    private func namedBikeRoutes(_ routes: [Route]) -> [Route] {
        guard !routes.isEmpty else { return [] }

        let indexed = Array(routes.enumerated())
        let strongestGreenway = indexed.max { lhs, rhs in
            bikeGreenwayScore(lhs.element) < bikeGreenwayScore(rhs.element)
        }
        let greenwayIndex = strongestGreenway.flatMap { candidate in
            bikeGreenwayScore(candidate.element) >= 8.0 || hasGreenwayVia(candidate.element) ? candidate.offset : nil
        }

        let directIndex = indexed
            .filter { $0.offset != greenwayIndex }
            .min { lhs, rhs in
                bikeDirectnessScore(lhs.element) < bikeDirectnessScore(rhs.element)
            }?.offset
            ?? indexed.min { lhs, rhs in
                bikeDirectnessScore(lhs.element) < bikeDirectnessScore(rhs.element)
            }?.offset

        let calmIndex = indexed
            .filter { $0.offset != greenwayIndex && $0.offset != directIndex }
            .max { lhs, rhs in
                bikeCalmScore(lhs.element) < bikeCalmScore(rhs.element)
            }?.offset

        var assigned: [Int: String] = [:]
        if let greenwayIndex { assigned[greenwayIndex] = "Greenway Ride" }
        if let directIndex { assigned[directIndex] = "Direct Ride" }
        if let calmIndex { assigned[calmIndex] = "Calm Streets" }

        let fallbacks = greenwayIndex == nil
            ? ["Direct Ride", "Calm Streets", "Easy Ride", "Balanced Ride"]
            : ["Direct Ride", "Greenway Ride", "Calm Streets", "Easy Ride"]
        return applyUniqueNames(to: routes, assigned: assigned, fallbacks: fallbacks)
    }

    private func applyUniqueNames(to routes: [Route], assigned: [Int: String], fallbacks: [String]) -> [Route] {
        var usedNames: Set<String> = []
        return routes.enumerated().map { index, route in
            var named = route
            let preferred = assigned[index]
                ?? fallbacks.first { !usedNames.contains($0.lowercased()) }
                ?? route.displayName(for: travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting))
            var candidate = preferred
            var suffix = 2
            while usedNames.contains(candidate.lowercased()) {
                candidate = "\(preferred) \(suffix)"
                suffix += 1
            }
            usedNames.insert(candidate.lowercased())
            named.name = candidate
            return named
        }
    }

    private func bikeGreenwayScore(_ route: Route) -> Double {
        let badgeBonus = route.bestDepartureLabel?.localizedCaseInsensitiveContains("car-free") == true ? 35.0 : 0.0
        let viaBonus = hasGreenwayVia(route) ? 55.0 : 0.0
        return route.carFreeBikeCoveragePercent * 1.45
            + route.protectedBikeCoveragePercent * 0.62
            + route.bikeInfraCoveragePercent * 0.18
            + badgeBonus
            + viaBonus
    }

    private func hasGreenwayVia(_ route: Route) -> Bool {
        route.prominentViaNames.contains { name in
            let lower = name.lowercased()
            return lower.contains("beltline")
                || lower.contains("greenway")
                || lower.contains("trail")
                || lower.contains("cycleway")
        }
    }

    private func bikeDirectnessScore(_ route: Route) -> Double {
        let miles = max(0.05, route.distanceMiles)
        return Double(route.durationMinutes) + miles * 3.5
    }

    private func bikeCalmScore(_ route: Route) -> Double {
        let safetyComponent = route.safetyDataAvailable ? route.safetyScore : 50
        return safetyComponent * 0.55
            + route.protectedBikeCoveragePercent * 0.22
            + route.bikeInfraCoveragePercent * 0.13
            - route.carFreeBikeCoveragePercent * 0.18
    }

    private func bikeFallbackName(for route: Route) -> String {
        if bikeGreenwayScore(route) >= 35 { return "Greenway Ride" }
        if route.type == .fastest { return "Direct Ride" }
        if route.type == .shadiest { return "Calm Streets" }
        return "Easy Ride"
    }

    private func routePreferences(for mode: TravelMode, startTime: Date) -> RoutePreferences {
        switch mode {
        case .walking:
            let night = isNightRouteTime(startTime)
            let priorities = walkingPriorities
            let wantsShade = priorities.contains(.stayingCool) || priorities.contains(.avoidingSunburn) || priorities.contains(.denseTreeCanopy)
            let wantsEasy = priorities.contains(.easierHills)
            return RoutePreferences(
                shadePreference: night ? 0.05 : (wantsShade ? 0.88 : 0.54),
                elevationTolerance: wantsEasy ? 0.22 : (night ? 0.32 : 0.45),
                weatherSensitivity: priorities.contains(.avoidingSunburn) || priorities.contains(.stayingCool) ? 0.82 : 0.60,
                timeOfDay: startTime,
                accessibilityNeeds: priorities.map(\.rawValue).sorted()
            )
        case .bicycling:
            let assist = bikeAssistMode
            return RoutePreferences(
                shadePreference: assist == .electric ? 0.38 : 0.45,
                elevationTolerance: assist == .electric ? 0.82 : 0.58,
                weatherSensitivity: assist == .electric ? 0.48 : 0.55,
                timeOfDay: startTime,
                accessibilityNeeds: ["bike:\(assist.rawValue)"]
            )
        case .transit:
            return RoutePreferences(
                shadePreference: 0.25,
                elevationTolerance: 0.50,
                weatherSensitivity: 0.45,
                timeOfDay: startTime,
                accessibilityNeeds: []
            )
        }
    }

    private func isNightRouteTime(_ date: Date) -> Bool {
        let hour = Double(Calendar.current.component(.hour, from: date))
            + Double(Calendar.current.component(.minute, from: date)) / 60.0
        return hour < 6.0 || hour >= 20.0
    }

    private func buildRouteComfortScore(
        for route: Route,
        preferences: RoutePreferences,
        weather: WeatherData,
        startTime: Date,
        includeShade: Bool
    ) -> ComfortScore {
        let averageShade = !includeShade ? 0.5 : route.shadeSegments.isEmpty
            ? normalizedScore(route.shadeScore / 100.0)
            : normalizedScore(route.shadeSegments.map(\.shadePercent).reduce(0, +) / Double(route.shadeSegments.count) / 100.0)
        let green = normalizedScore(route.greenScore / 100.0)
        let cleanAir = route.airQualitySource == "google_air_quality"
            ? 1.0 - normalizedScore(route.aqiScore / 100.0)
            : 0.5
        let quiet = 1.0 - normalizedScore(route.noiseScore / 100.0)
        let safety = route.safetyDataAvailable ? normalizedScore(route.safetyScore / 100.0) : 0.5
        let elevationPenalty = min(1.0, Double(route.elevationGainFt) / 280.0)
        let isNight = isNightRouteTime(startTime)

        let preferredSunBalance = preferences.shadePreference >= 0
            ? averageShade
            : (1.0 - averageShade)
        let base: Double
        if isNight {
            base = 34.0
                + safety * 28.0
                + quiet * 8.0
                + cleanAir * 6.0
                + green * 5.0
        } else {
            base = 42.0
                + safety * 14.0
                + green * 10.0
                + cleanAir * 8.0
                + quiet * 7.0
        }

        let shadeComponent = !includeShade || isNight ? 0.0 : (preferredSunBalance - 0.5) * 22.0 * abs(preferences.shadePreference)
        let elevationComponent = -(elevationPenalty * (isNight ? 24.0 : 16.0) * (1.0 - preferences.elevationTolerance))
        let heatPenalty = max(0.0, weather.tempF - 82.0) / 18.0
        let coldPenalty = max(0.0, 42.0 - weather.tempF) / 22.0
        let uvPenalty = max(0.0, weather.uvIndex - 5.0) / 6.0 * (1.0 - averageShade)
        let weatherComponent = -(min(1.0, heatPenalty + coldPenalty + uvPenalty) * 14.0 * preferences.weatherSensitivity)

        let hour = Double(Calendar.current.component(.hour, from: startTime))
            + Double(Calendar.current.component(.minute, from: startTime)) / 60.0
        let timeOfDayComponent: Double
        switch hour {
        case 6..<10, 17..<20: timeOfDayComponent = 5.0
        case 11..<16:         timeOfDayComponent = averageShade >= 0.55 ? 1.5 : -5.0
        case 20...24, 0..<6:  timeOfDayComponent = safety >= 0.78 ? 2.0 : -10.0
        default:              timeOfDayComponent = 0.0
        }

        let personalizedComponent = includeShade && !isNight && route.type == .shadiest && preferences.shadePreference > 0.5 ? 3.0 : 0.0

        return ComfortScore(
            baseScore: base,
            shadeComponent: shadeComponent,
            elevationComponent: elevationComponent,
            weatherComponent: weatherComponent,
            timeOfDayComponent: timeOfDayComponent,
            personalizedComponent: personalizedComponent
        )
    }

    private func routeShadeFraction(route: Route, index: Int, totalSteps: Int) -> Double {
        guard FeatureGate.isEnabled(.shadeRouting) else { return 0 }
        guard !route.shadeSegments.isEmpty else {
            return normalizedScore(route.shadeScore / 100.0)
        }
        let routeIndex = totalSteps <= 1
            ? 0
            : Int((Double(index) / Double(totalSteps - 1)) * Double(max(0, route.shadeSegments.count - 1)))
        let clampedIndex = min(max(routeIndex, 0), route.shadeSegments.count - 1)
        return normalizedScore(route.shadeSegments[clampedIndex].shadePercent / 100.0)
    }

    // MARK: - Phase 2 live route context
    private func startLiveRouteContextTimer() {
        liveRouteContextTimer?.invalidate()
        liveRouteContextTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshLiveRouteContext()
            }
        }
    }

    private func refreshLiveRouteContext() {
        guard departureDate == nil else { return }
        applyLiveConditionsToRoutes()
    }

    private func applyLiveConditionsToRoutes() {
        guard !availableRoutes.isEmpty else { return }

        let selectedId = selectedRoute?.id
        var enriched = availableRoutes.map(enrichRouteForComfort)

        if travelMode == .walking || travelMode == .bicycling {
            let bestId = enriched.max(by: { $0.comfortScore.total < $1.comfortScore.total })?.id
            enriched = enriched.map { route in
                var copy = route
                copy.isRecommended = copy.id == bestId
                return copy
            }
        }

        let tierEnriched = routesRespectingShadeTier(enriched)
        availableRoutes = tierEnriched

        if let selectedId, let refreshed = tierEnriched.first(where: { $0.id == selectedId }) {
            var selected = refreshed
            selected.steps = enrichSteps(refreshed.steps.isEmpty ? activeRouteSteps : refreshed.steps, for: refreshed)
            selectedRoute = selected
            activeRouteSteps = selected.steps
        } else if let recommended = tierEnriched.first(where: { $0.isRecommended }) ?? tierEnriched.first {
            selectRoute(recommended)
        }
    }

    private func refreshRouteRestStops(for route: Route) {
        guard restStopsEnabled,
              travelMode == .walking || travelMode == .bicycling else {
            clearRestStopRoute(restoreOriginal: true)
            return
        }
        guard FeatureGate.isEnabled(.restStops) else {
            clearRestStopRoute(restoreOriginal: true)
            showUpgradePaywall = true
            return
        }
        guard route.polylineCoords.count >= 2 else { return }

        routeRestStopsTask?.cancel()
        isFetchingRouteRestStops = true
        restStopLoading = true
        restStopError = nil

        let routeID = route.id
        let baseRoute = restStopBaseRoutes[routeID] ?? route
        restStopBaseRoutes[routeID] = baseRoute
        let origin = baseRoute.polylineCoords.first ?? customOrigin?.coordinate ?? userLocation ?? route.polylineCoords[0]
        let destination = baseRoute.polylineCoords.last ?? selectedDestination?.coordinate ?? route.polylineCoords[route.polylineCoords.count - 1]
        let excludedPlaceIDs = Array(restStopExcludedPlaceIDs[routeID] ?? [])
        let excludedOSMIDs = Array(restStopExcludedOSMIDs[routeID] ?? [])

        routeRestStopsTask = Task {
            let response = try? await BrightMapsAPI.fetchRestStopRoute(
                route: baseRoute,
                origin: origin,
                destination: destination,
                travelMode: travelMode,
                intervalMinutes: restStopIntervalMinutes,
                departureDate: departureDate,
                excludedPlaceIDs: excludedPlaceIDs,
                excludedOSMIDs: excludedOSMIDs,
                authToken: sessionToken
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                isFetchingRouteRestStops = false
                restStopLoading = false
                guard selectedRoute?.id == routeID else { return }
                guard let response else {
                    restStopError = "Couldn't find rest stops right now. Try again shortly."
                    routeRestStops = []
                    routeRestStopSummary = nil
                    layerRestStopData = nil
                    return
                }

                restStopResponse = response
                let mapStops = response.foundStops.compactMap(\.legacyMapStop)
                routeRestStops = mapStops
                routeRestStopSummary = restStopSummary(for: mapStops, route: baseRoute)
                layerRestStopData = mapStops.isEmpty ? nil : RestStopLayerData(stops: mapStops)
                applyRestStopRoute(response, to: routeID)
            }
        }
    }

    func setRestStopsEnabled(_ enabled: Bool) {
        guard enabled != restStopsEnabled else { return }
        if enabled && !FeatureGate.isEnabled(.restStops) {
            showUpgradePaywall = true
            return
        }
        restStopsEnabled = enabled
        if enabled {
            if !Self.supportedRestStopIntervals.contains(restStopIntervalMinutes) {
                restStopIntervalMinutes = 30
            }
            if let selectedRoute {
                refreshRouteRestStops(for: selectedRoute)
            }
        } else {
            clearRestStopRoute(restoreOriginal: true)
        }
    }

    func setRestStopInterval(_ minutes: Int) {
        let normalized = Self.supportedRestStopIntervals.contains(minutes) ? minutes : 30
        guard restStopIntervalMinutes != normalized else { return }
        restStopIntervalMinutes = normalized
        guard restStopsEnabled else { return }
        routeRestStopsTask?.cancel()
        routeRestStopsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, let route = self.selectedRoute else { return }
                self.refreshRouteRestStops(for: route)
            }
        }
    }

    func removeRestStop(_ stop: RestStopRouteStop) {
        guard let routeID = selectedRoute?.id else { return }
        if let placeID = stop.placeID {
            restStopExcludedPlaceIDs[routeID, default: []].insert(placeID)
        }
        if let osmID = stop.osmID {
            restStopExcludedOSMIDs[routeID, default: []].insert(osmID)
        }
        if let selectedRoute {
            refreshRouteRestStops(for: selectedRoute)
        }
    }

    private func applyRestStopRoute(_ response: RestStopRouteResponse, to routeID: UUID) {
        let coords = response.updatedPolylineCoordinates
        guard coords.count >= 2 else { return }

        func adjusted(_ route: Route) -> Route {
            var updated = route
            updated.polylineCoords = coords
            updated.stepSegments = []
            updated.shadeSegments = []
            updated.enrichmentState = .complete
            return updated
        }

        if let current = selectedRoute, current.id == routeID {
            selectedRoute = adjusted(current)
        }
        if let index = availableRoutes.firstIndex(where: { $0.id == routeID }) {
            availableRoutes[index] = adjusted(availableRoutes[index])
        }
    }

    private func clearRestStopRoute(restoreOriginal: Bool) {
        routeRestStopsTask?.cancel()
        isFetchingRouteRestStops = false
        restStopLoading = false
        restStopError = nil
        restStopResponse = nil
        routeRestStops = []
        routeRestStopSummary = nil
        layerRestStopData = nil

        guard restoreOriginal, let routeID = selectedRoute?.id, let original = restStopBaseRoutes[routeID] else { return }
        selectedRoute = original
        if let index = availableRoutes.firstIndex(where: { $0.id == routeID }) {
            availableRoutes[index] = original
        }
    }

    private func selectIntervalRestStops(from stops: [RestStop], for route: Route) -> [RestStop] {
        guard !stops.isEmpty else { return [] }
        let routeMeters = max(0, route.distanceMiles * 1609.344)
        guard routeMeters > 0, route.durationMinutes > 0 else { return Array(stops.prefix(3)) }

        let intervalMinutes = max(5, restStopIntervalMinutes)
        let metersPerMinute = routeMeters / Double(max(1, route.durationMinutes))
        let intervalMeters = max(250, metersPerMinute * Double(intervalMinutes))
        guard intervalMeters < routeMeters else { return [] }

        var selected: [RestStop] = []
        var usedIDs = Set<String>()
        var target = intervalMeters
        while target < routeMeters - min(250, intervalMeters * 0.25) {
            let maxDelta = max(220, intervalMeters * 0.55)
            if let candidate = stops
                .filter({ !usedIDs.contains($0.id) })
                .min(by: {
                    abs($0.distanceAlongRouteMeters - target) < abs($1.distanceAlongRouteMeters - target)
                }),
               abs(candidate.distanceAlongRouteMeters - target) <= maxDelta {
                selected.append(candidate)
                usedIDs.insert(candidate.id)
            }
            target += intervalMeters
        }
        return selected
    }

    private func restStopSummary(for stops: [RestStop], route: Route) -> RestStopSummary {
        let routeMeters = max(0, route.distanceMiles * 1609.344)
        let checkpoints = ([0.0] + stops.map(\.distanceAlongRouteMeters) + [routeMeters]).sorted()
        let longestGap = zip(checkpoints, checkpoints.dropFirst())
            .map { max(0, $1 - $0) }
            .max() ?? routeMeters
        return RestStopSummary(
            count: stops.count,
            byKind: Dictionary(grouping: stops, by: { $0.kind.rawValue })
                .mapValues(\.count),
            longestGapMeters: longestGap
        )
    }

    private func maybeRunAdaptiveWeatherReroute(with newWeather: WeatherData) {
        guard departureDate == nil,
              screenState == .activeNavigation,
              travelMode == .walking || travelMode == .bicycling,
              Date().timeIntervalSince(lastAdaptiveWeatherRerouteAt) > 5 * 60,
              let selectedRoute else { return }

        let highHeatExposure = newWeather.tempF >= 86 && newWeather.uvIndex >= 5 && selectedRoute.shadeScore < 55
        let poorAirExposure = newWeather.aqiValue >= 101 && selectedRoute.aqiScore >= 55
        guard highHeatExposure || poorAirExposure else { return }

        lastAdaptiveWeatherRerouteAt = Date()
        Task {
            await rerouteFromCurrentLocation()
        }
    }

    func recordComfortFeedback(
        route: Route,
        rating: Int,
        shadePercentExperienced: Double,
        comfortScore: Double,
        actualDurationMinutes: Int
    ) {
        guard (1...5).contains(rating) else { return }
        var updated = comfortFeedbackHistory
        updated.removeAll { $0.routeId == route.id }
        updated.insert(
            ComfortFeedbackRecord(
                routeId: route.id,
                rating: rating,
                shadePercentExperienced: shadePercentExperienced,
                comfortScore: comfortScore,
                durationMinutes: actualDurationMinutes,
                distanceMiles: route.distanceMiles,
                createdAt: Date()
            ),
            at: 0
        )
        // Local cache retained as offline-resilient layer; backend is the source of truth.
        comfortFeedbackHistory = updated
        persistComfortFeedbackHistory()

        // Fire-and-forget backend sync; ignore network errors (local cache remains valid).
        let dest = route.polylineCoords.last
        let token = sessionToken
        Task.detached {
            await BrightMapsAPI.submitRouteFeedback(
                routeBackendId: nil,
                rating: rating,
                comfortDimension: "comfort",
                lat: dest?.latitude,
                lng: dest?.longitude,
                note: nil,
                authToken: token
            )
        }
    }

    private func loadComfortFeedbackHistory() {
        guard let data = comfortFeedbackHistoryJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([ComfortFeedbackRecord].self, from: data) else {
            comfortFeedbackHistory = []
            return
        }
        comfortFeedbackHistory = decoded
    }

    private func persistComfortFeedbackHistory() {
        guard let data = try? JSONEncoder().encode(comfortFeedbackHistory),
              let json = String(data: data, encoding: .utf8) else { return }
        comfortFeedbackHistoryJSON = json
    }

    // MARK: - Nearby places
    func fetchNearbyPlacesIfNeeded(
        from coordinate: CLLocationCoordinate2D,
        type: String = "restaurant",
        radius: Int = 1000,
        trigger: NearbyPlacesTrigger = .sheetOpened
    ) {
        let key = CoordinateCacheKey.nearby(
            lat: coordinate.latitude,
            lng: coordinate.longitude,
            radius: radius,
            type: type
        )
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)

        if let cached = nearbyCacheEntry {
            let movedDistance = origin.distance(from: cached.origin)
            if cached.key == key, cached.isFresh(ttl: nearbySearchTTL), movedDistance < nearbySearchDistanceMeters {
                nearbyPlaces = cached.places
                return
            }
            if trigger == .activeNavigation, cached.isFresh(ttl: nearbySearchTTL), movedDistance < nearbySearchDistanceMeters {
                return
            }
        }

        nearbySearchTask?.cancel()
        nearbySearchTask = Task {
            let places = (try? await BrightMapsAPI.fetchNearbyPlaces(
                lat: coordinate.latitude,
                lng: coordinate.longitude,
                type: type,
                radius: radius
            )) ?? []
            guard !Task.isCancelled else { return }
            await MainActor.run {
                nearbyPlaces = places
                nearbyCacheEntry = NearbyPlacesCacheEntry(
                    key: key,
                    origin: origin,
                    fetchedAt: Date(),
                    places: places
                )
            }
        }
    }

    // MARK: - Weather + AQI
    func fetchWeather(lat: Double, lng: Double) {
        let requestLocation = CLLocation(latitude: lat, longitude: lng)
        refreshAQIIfNeeded(lat: lat, lng: lng, location: requestLocation)
        let movedFar = lastWeatherLocation.map { requestLocation.distance(from: $0) > weatherDistanceThresholdMeters } ?? true
        let staleFetch = Date().timeIntervalSince(lastWeatherFetchAt) > weatherTimeThresholdSeconds
        guard movedFar || staleFetch else { return }
        // Location updates fire every few seconds while moving. Without this
        // guard, every tick would spawn another concurrent weather/AQI
        // request until the first one resolves.
        guard !isFetchingWeather else { return }
        isFetchingWeather = true
        Task {
            defer { isFetchingWeather = false }

            do {
                // The server provider (Google Weather / Open-Meteo) is also
                // used by Trip Forecast, keeping the map and forecast on the
                // same observation.
                let sample = try await BrightMapsAPI.fetchCurrentWeather(lat: lat, lng: lng)
                let data = WeatherData(
                    tempF: sample.temperatureF,
                    weatherCode: sample.weatherCode,
                    isDay: sample.isDay,
                    aqiValue: weatherData.aqiValue,
                    aqiLabel: weatherData.aqiLabel,
                    uvIndex: sample.uvIndex
                )
                await MainActor.run {
                    commitWeatherData(data, lat: lat, lng: lng)
                    lastWeatherLocation = requestLocation
                    lastWeatherFetchAt = Date()
                }
            } catch {
                // Leave the dedup timestamps untouched so the next location
                // update retries rather than displaying stale conditions for
                // the full refresh window.
            }
        }
    }

    private func refreshAQIIfNeeded(lat: Double, lng: Double, location: CLLocation) {
        let movedFar = lastAQILocation.map { location.distance(from: $0) > weatherDistanceThresholdMeters } ?? true
        let retryInterval: TimeInterval = weatherData.aqiValue > 0 ? 10 * 60 : 45
        let stale = Date().timeIntervalSince(lastAQIAttemptAt) >= retryInterval
        guard movedFar || stale, !isFetchingAQI else { return }

        isFetchingAQI = true
        lastAQIAttemptAt = Date()
        Task {
            defer { isFetchingAQI = false }
            guard let sample = try? await BrightMapsAPI.fetchAQISample(lat: lat, lng: lng) else { return }
            var updated = weatherData
            updated.aqiValue = sample.aqi
            updated.aqiLabel = sample.label
            lastAQILocation = location
            commitWeatherData(updated, lat: lat, lng: lng)
        }
    }

    private func commitWeatherData(_ data: WeatherData, lat: Double, lng: Double) {
        weatherData = data
        environmentConditions = EnvironmentConditions(
            aqi: data.aqiValue,
            aqiLabel: data.aqiLabel,
            shadePercent: selectedRoute.map { Int($0.shadeScore.rounded()) } ?? 0,
            noiseLevel: selectedRoute.map { $0.noiseScore < 35 ? "Quiet" : ($0.noiseScore < 65 ? "Moderate" : "Busy") } ?? "Live",
            uvIndex: Int(data.uvIndex.rounded())
        )
        if activeMapLayers.contains("aqi") {
            layerAQIData = AQILayerData(samples: [
                AQILayerData.Sample(
                    lat: lat,
                    lng: lng,
                    aqi: data.aqiValue,
                    label: data.aqiLabel,
                    pedestrianLabel: "Updated with live weather",
                    confidence: 0.7
                )
            ])
        }
        applyLiveConditionsToRoutes()
        maybeRunAdaptiveWeatherReroute(with: data)
    }

    private func aqiLabel(for aqi: Double) -> String {
        switch aqi {
        case 0..<51:   return "Good"
        case 51..<101: return "Moderate"
        case 101..<151: return "Sensitive"
        default:       return "Unhealthy"
        }
    }

    private func comfortCanvasCacheKey(for bounds: MapBounds) -> String {
        func snap(_ value: Double) -> Double {
            (value / 0.005).rounded() * 0.005
        }
        return [
            String(format: "%.3f", snap(bounds.south)),
            String(format: "%.3f", snap(bounds.west)),
            String(format: "%.3f", snap(bounds.north)),
            String(format: "%.3f", snap(bounds.east)),
        ].joined(separator: "|")
    }

    func fetchComfortCanvasIfNeeded(bounds: MapBounds) {
        let requestKey = comfortCanvasCacheKey(for: bounds)
        comfortCanvasRequestKey = requestKey
        Task {
            await _fetchComfortCanvasIfNeeded(bounds: bounds, requestKey: requestKey)
        }
    }

    @MainActor
    private func _fetchComfortCanvasIfNeeded(bounds: MapBounds, requestKey: String) async {
        guard activeMapLayers.contains(BrightMapsTheme.LayerID.comfort) else {
            comfortCanvasData = nil
            return
        }
        guard travelMode == .walking || travelMode == .bicycling else {
            comfortCanvasData = nil
            return
        }
        guard screenState == .home || screenState == .routePreview else { return }

        let key = comfortCanvasCacheKey(for: bounds)
        if let cached = comfortCanvasCache[key], cached.expiresAt > Date() {
            guard comfortCanvasRequestKey == requestKey else { return }
            comfortCanvasData = cached.data
            return
        }

        do {
            let data = try await BrightMapsAPI.fetchComfortCanvas(bounds: bounds)
            guard comfortCanvasRequestKey == requestKey else { return }
            comfortCanvasCache[key] = ComfortCanvasCacheEntry(
                bounds: bounds,
                expiresAt: Date().addingTimeInterval(15 * 60),
                data: data
            )
            comfortCanvasData = data
        } catch {
            print("Failed to fetch comfort canvas: \(error)")
        }
    }

    // MARK: - Layer data
    func fetchLayerData(layer: String, bounds: (south: Double, west: Double, north: Double, east: Double)) {
        let requestKey = layerDataCacheKey(layer: layer, bounds: bounds)
        layerDataRequestKeys[layer] = requestKey
        Task {
            await _fetchLayerData(layer: layer, bounds: bounds, requestKey: requestKey)
        }
    }

    private func layerDataCacheKey(layer: String, bounds: (south: Double, west: Double, north: Double, east: Double)) -> String {
        [
            layer,
            String(format: "%.3f", bounds.south),
            String(format: "%.3f", bounds.west),
            String(format: "%.3f", bounds.north),
            String(format: "%.3f", bounds.east)
        ].joined(separator: "|")
    }

    private func citySlug(for bounds: MapBounds) -> String {
        let lat = (bounds.south + bounds.north) / 2
        let lng = (bounds.west + bounds.east) / 2
        let cities: [(slug: String, minLon: Double, minLat: Double, maxLon: Double, maxLat: Double)] = [
            ("atlanta", -84.9, 33.4, -84.0, 34.2),
            ("phoenix", -112.8, 33.0, -111.5, 33.9),
            ("miami", -80.7, 25.4, -80.0, 26.3),
            ("houston", -95.9, 29.4, -94.9, 30.2),
            ("dallas", -97.5, 32.4, -96.4, 33.3),
            ("nyc", -74.5, 40.4, -73.6, 41.1),
            ("chicago", -88.3, 41.5, -87.5, 42.3),
            ("los_angeles", -118.7, 33.7, -117.6, 34.4),
            ("san_francisco", -122.6, 37.4, -121.7, 38.0),
            ("washington_dc", -77.5, 38.7, -76.8, 39.2),
            ("boston", -71.5, 42.1, -70.8, 42.6),
            ("seattle", -122.5, 47.3, -121.9, 47.8),
            ("austin", -98.1, 30.0, -97.4, 30.7),
            ("denver", -105.3, 39.5, -104.6, 40.0),
            ("nashville", -87.1, 35.9, -86.4, 36.4),
            ("portland", -123.0, 45.3, -122.3, 45.7),
            ("san_diego", -117.4, 32.5, -116.8, 33.1),
            ("philadelphia", -75.5, 39.8, -74.9, 40.2),
            ("new_orleans", -90.4, 29.8, -89.6, 30.2),
            ("tampa", -82.8, 27.7, -82.1, 28.2),
            ("charlotte", -81.2, 35.0, -80.5, 35.5),
            ("birmingham", -87.1, 33.3, -86.5, 33.7),
            ("savannah", -81.4, 31.9, -80.9, 32.2),
            ("charleston", -80.3, 32.6, -79.8, 33.0),
            ("salt_lake_city", -112.2, 40.4, -111.6, 40.9),
        ]
        return cities.first { city in
            city.minLat <= lat && lat <= city.maxLat && city.minLon <= lng && lng <= city.maxLon
        }?.slug ?? ""
    }

    private func exploreOriginCoordinate() -> CLLocationCoordinate2D? {
        if let customOrigin {
            return customOrigin.coordinate
        }
        if hasRouteGradeLocation, let userLocation {
            return userLocation
        }
        return cameraPosition.coordinate
    }

    private func requireExploreOrigin() -> CLLocationCoordinate2D? {
        guard let origin = exploreOriginCoordinate() else {
            exploreErrorMessage = "Waiting for your location..."
            return nil
        }
        exploreErrorMessage = nil
        return origin
    }

    private func exploreBounds(around origin: CLLocationCoordinate2D) -> MapBounds {
        let delta = 0.025
        return MapBounds(
            south: origin.latitude - delta,
            west: origin.longitude - delta * 1.5,
            north: origin.latitude + delta,
            east: origin.longitude + delta * 1.5
        )
    }

    func enterRoundTripExplore() {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .roundTrip
        selectedExploreFeatureID = nil
        availableRoutes = []
        selectedRoute = nil
        exploreErrorMessage = nil
        mapLayerError = nil
        activeMapLayers.remove(MapLayerType.comfort.rawValue)
        activeMapLayers.remove(MapLayerType.trails.rawValue)
    }

    func enterWanderExplore() {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .wander
        selectedExploreFeatureID = nil
        availableRoutes = []
        selectedRoute = nil
        exploreErrorMessage = nil
        mapLayerError = nil
        activeMapLayers.insert(MapLayerType.comfort.rawValue)
    }

    func refreshActiveExploreModeIfNeeded() {
        guard mapMode == .explore else { return }
        guard FeatureGate.isEnabled(.wanderMode) else {
            mapMode = .navigate
            exploreErrorMessage = nil
            return
        }
        switch exploreMode {
        case .comfortCorridors:
            if mapLayerData[MapLayerType.comfort.rawValue]?.features.isEmpty ?? true {
                loadComfortCorridorsExplore()
            }
        case .trails:
            if mapLayerData[MapLayerType.trails.rawValue]?.features.isEmpty ?? true {
                loadTrailDiscoveryExplore(minShadePercent: trailMinShadePercent)
            }
        case .roundTrip:
            if availableRoutes.isEmpty {
                loadRoundTripExploreRoutes(durationMinutes: roundTripDurationMinutes)
            }
        case .wander:
            if mapLayerData[MapLayerType.comfort.rawValue]?.features.isEmpty ?? true {
                loadWanderLoops()
            }
        }
    }

    private func exploreTargetDistanceMeters(for durationMinutes: Int, mode: TravelMode) -> Double {
        let metersPerMinute = mode == .bicycling ? 250.0 : 80.0
        return max(500.0, min(25_000.0, Double(durationMinutes) * metersPerMinute))
    }

    func loadComfortCorridorsExplore() {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .comfortCorridors
        selectedExploreFeatureID = nil
        availableRoutes = []
        selectedRoute = nil
        activeMapLayers.insert(MapLayerType.comfort.rawValue)
        guard let origin = requireExploreOrigin() else { return }
        let layerID = MapLayerType.comfort.rawValue
        let city = citySlug(for: exploreBounds(around: origin))

        Task { @MainActor in
            mapLayerLoadingIDs.insert(layerID)
            defer { mapLayerLoadingIDs.remove(layerID) }
            do {
                let data = try await BrightMapsAPI.fetchComfortCorridors(
                    lat: origin.latitude,
                    lng: origin.longitude,
                    budgetMinutes: 30,
                    travelMode: travelMode,
                    citySlug: city
                )
                mapLayerData[layerID] = data
                mapLayerError = nil
                exploreErrorMessage = data.features.isEmpty ? "No comfort data available for this area yet." : nil
            } catch {
                mapLayerError = "Could not load comfort corridors"
                exploreErrorMessage = "Couldn't load comfort corridors — check your connection."
                print("Failed to load comfort corridors: \(error)")
            }
        }
    }

    func loadTrailDiscoveryExplore(minShadePercent: Double? = nil) {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .trails
        selectedExploreFeatureID = nil
        availableRoutes = []
        selectedRoute = nil
        activeMapLayers.insert(MapLayerType.trails.rawValue)
        if let minShadePercent {
            trailMinShadePercent = minShadePercent
        }
        guard let origin = requireExploreOrigin() else { return }
        let layerID = MapLayerType.trails.rawValue
        let city = citySlug(for: exploreBounds(around: origin))

        Task { @MainActor in
            mapLayerLoadingIDs.insert(layerID)
            defer { mapLayerLoadingIDs.remove(layerID) }
            do {
                let data = try await BrightMapsAPI.fetchExploreTrails(
                    lat: origin.latitude,
                    lng: origin.longitude,
                    radiusMeters: 3000,
                    minShadePercent: trailMinShadePercent,
                    travelMode: travelMode,
                    citySlug: city
                )
                mapLayerData[layerID] = data
                mapLayerError = nil
                exploreErrorMessage = data.features.isEmpty ? "No trails found near your location." : nil
            } catch {
                mapLayerError = "Could not load nearby trails"
                exploreErrorMessage = "Couldn't load trails — check your connection."
                print("Failed to load trails: \(error)")
            }
        }
    }

    func loadRoundTripExploreRoutes(targetDistanceMeters: Double? = nil, durationMinutes: Int? = nil) {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .roundTrip
        if let durationMinutes {
            roundTripDurationMinutes = durationMinutes
        }
        guard let origin = requireExploreOrigin() else { return }
        let city = citySlug(for: exploreBounds(around: origin))
        let requestedDistance = targetDistanceMeters ?? exploreTargetDistanceMeters(for: roundTripDurationMinutes, mode: travelMode)

        Task { @MainActor in
            isRouteFetchInProgress = true
            defer { isRouteFetchInProgress = false }
            do {
                let routes = try await BrightMapsAPI.fetchRoundTripRoutes(
                    origin: origin,
                    targetDistanceMeters: requestedDistance,
                    travelMode: travelMode,
                    comfortPreference: comfortPreference,
                    departureTime: departureDate,
                    citySlug: city
                )
                guard !routes.isEmpty else {
                    exploreErrorMessage = "No comfortable loops found near your location. Try a different duration."
                    return
                }
                setAvailableRoutes(routes, refreshExtras: false)
                if let selected = selectedRoute ?? routes.first(where: { $0.isRecommended }) ?? routes.first {
                    selectedExploreFeatureID = selected.id.uuidString
                    fitBoundsRequest = FitBoundsRequest(coordinates: selected.polylineCoords, paddingPts: 80)
                }
                exploreErrorMessage = nil
                screenState = .home
            } catch {
                exploreErrorMessage = "Couldn't load loops — check your connection."
                print("Failed to load round-trip routes: \(error)")
            }
        }
    }

    // MARK: — Wander Mode (comfort corridor loop discovery)
    @Published var wanderSummary: String?
    @Published var wanderDurationMinutes: Int = 45

    func loadWanderLoops() {
        guard FeatureGate.isEnabled(.wanderMode) else {
            showUpgradePaywall = true
            return
        }
        mapMode = .explore
        exploreMode = .wander
        activeMapLayers.insert(MapLayerType.comfort.rawValue)
        guard let origin = requireExploreOrigin() else { return }
        let layerID = MapLayerType.comfort.rawValue
        let city = citySlug(for: exploreBounds(around: origin))
        let budget = wanderDurationMinutes

        Task { @MainActor in
            mapLayerLoadingIDs.insert(layerID)
            defer { mapLayerLoadingIDs.remove(layerID) }
            do {
                let result = try await BrightMapsAPI.fetchWanderLoops(
                    origin: origin,
                    durationMinutes: budget,
                    travelMode: travelMode,
                    citySlug: city
                )
                if FeatureGate.isEnabled(.wanderMode) {
                    mapLayerData[layerID] = result.layerData
                    wanderSummary = result.summary
                } else {
                    let gatedFeatures = result.layerData.features.enumerated().map { index, feature in
                        var gated = feature
                        if index > 0 {
                            gated.properties["locked"] = "true"
                        }
                        return gated
                    }
                    mapLayerData[layerID] = MapLayerData(layerType: .comfort, features: gatedFeatures)
                    wanderSummary = result.summary + " Unlock every loop with Pro."
                }
                mapLayerError = nil
                exploreErrorMessage = result.layerData.features.isEmpty ? "No comfortable loops found near your location. Try a different time budget." : nil
            } catch {
                wanderSummary = nil
                mapLayerError = "Could not find wander loops nearby"
                exploreErrorMessage = "Couldn't load wander loops — check your connection."
                print("Failed to load wander loops: \(error)")
            }
        }
    }

    // MARK: — Pinned Destination Shade Preview (long-press on map)
    @Published var pinnedPreview: PinnedRoutePreview?
    @Published var pinnedCoordinate: CLLocationCoordinate2D?
    @Published var pinnedPreviewLoading = false

    func loadPinnedDestinationPreview(at coordinate: CLLocationCoordinate2D) {
        guard screenState == .home || screenState == .search else { return }
        guard let origin = exploreOriginCoordinate() else {
            pinnedPreview = nil
            pinnedPreviewLoading = false
            showError("Waiting for your current location before previewing this route.")
            return
        }
        let city = citySlug(for: exploreBounds(around: coordinate))
        pinnedCoordinate = coordinate
        pinnedPreview = nil

        Task { @MainActor in
            pinnedPreviewLoading = true
            defer { pinnedPreviewLoading = false }
            do {
                let preview = try await BrightMapsAPI.fetchRoutePreview(
                    origin: origin,
                    destination: coordinate,
                    travelMode: travelMode,
                    citySlug: city
                )
                // The user may have dropped a newer pin while this was in flight.
                guard pinnedCoordinate == coordinate else { return }
                withAnimation(BrightMapsTheme.Anim.spring) {
                    pinnedPreview = preview
                }
            } catch {
                guard pinnedCoordinate == coordinate else { return }
                dismissPinnedPreview()
                errorMessage = "Could not preview a walk to that spot"
                print("Failed to load pinned destination preview: \(error)")
            }
        }
    }

    func navigateToPinnedDestination() {
        guard let destination = pinnedCoordinate else { return }
        dismissPinnedPreview()
        Task { @MainActor in
            await fetchRoutes(to: destination)
        }
    }

    func dismissPinnedPreview() {
        withAnimation(BrightMapsTheme.Anim.spring) {
            pinnedPreview = nil
            pinnedCoordinate = nil
        }
    }

    func loadTripCompletionSummaryIfPossible() {
        guard let route = selectedRoute,
              let routeID = route.backendRouteID,
              !routeID.isEmpty else { return }

        let now = Date()
        let startedAt = now.addingTimeInterval(-TimeInterval(max(1, route.durationMinutes) * 60))
        let distanceMeters = route.distanceMiles * 1609.34
        let fallbackBoundsOrigin = route.polylineCoords.first
            ?? selectedDestination?.coordinate
            ?? userLocation
            ?? cameraPosition.coordinate
        let bounds = route.polylineCoords.isEmpty ? exploreBounds(around: fallbackBoundsOrigin) : MapBounds(
            south: route.polylineCoords.map(\.latitude).min() ?? cameraPosition.latitude,
            west: route.polylineCoords.map(\.longitude).min() ?? cameraPosition.longitude,
            north: route.polylineCoords.map(\.latitude).max() ?? cameraPosition.latitude,
            east: route.polylineCoords.map(\.longitude).max() ?? cameraPosition.longitude
        )
        let city = citySlug(for: bounds)

        Task { @MainActor in
            tripCompletionLoading = true
            defer { tripCompletionLoading = false }
            do {
                tripCompletionSummary = try await BrightMapsAPI.completeTrip(
                    routeID: routeID,
                    actualStartTime: startedAt,
                    actualEndTime: now,
                    distanceWalkedMeters: distanceMeters,
                    citySlug: city
                )
            } catch {
                print("Failed to load trip completion summary: \(error)")
            }
        }
    }

    @MainActor
    private func _fetchLayerData(layer: String, bounds: (south: Double, west: Double, north: Double, east: Double), requestKey: String) async {
        // Amenities is a v1Case (so it appears in the map layer panel and
        // auto-refetches on pan), but it's Pro-gated and its backend response
        // is the rest-stops `{stops, summary}` shape rather than a GeoJSON
        // FeatureCollection, so it's handled by its own case below instead of
        // the generic v1-layer branch.
        if let layerType = MapLayerType(rawValue: layer), layerType.isV1Layer, layerType != .amenities {
            let mapBounds = MapBounds(south: bounds.south, west: bounds.west, north: bounds.north, east: bounds.east)
            mapLayerLoadingIDs.insert(layer)
            defer { mapLayerLoadingIDs.remove(layer) }
            do {
                let data = try await layerDataManager.data(
                    for: layerType,
                    bounds: mapBounds,
                    citySlug: citySlug(for: mapBounds),
                    departureTime: departureDate
                )
                guard layerDataRequestKeys[layer] == requestKey else { return }
                mapLayerData[layer] = data
                mapLayerError = nil
            } catch {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                mapLayerError = "Could not load \(layerType.displayName.lowercased()) layer"
                print("Failed to fetch \(layer) layer: \(error)")
            }
            return
        }

        let baseURL = "\(BrightMapsAPI.backendURL())/api"
        switch layer {
        case "shade":
            var comps = URLComponents(string: "\(baseURL)/shadow-map")!
            comps.queryItems = [
                URLQueryItem(name: "south", value: "\(bounds.south)"),
                URLQueryItem(name: "west",  value: "\(bounds.west)"),
                URLQueryItem(name: "north", value: "\(bounds.north)"),
                URLQueryItem(name: "east",  value: "\(bounds.east)"),
            ]
            guard let url = comps.url,
                  let (data, _) = try? await URLSession.shared.data(for: BrightMapsDeviceIdentity.request(url: url)),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = (json["shadows"] as? [[String: Any]]) ?? (json["features"] as? [[String: Any]]) else { return }
            let polygons: [[[Double]]] = {
                var acc: [[[Double]]] = []
                for feat in features {
                    let geom = feat["geometry"] as? [String: Any] ?? feat
                    let geoType = geom["type"] as? String ?? ""
                    if geoType == "MultiPolygon",
                       let multi = geom["coordinates"] as? [[[[Double]]]] {
                        for poly in multi {
                            if let ring = poly.first { acc.append(ring) }
                        }
                    } else if let coords = geom["coordinates"] as? [[[Double]]],
                              let ring = coords.first {
                        acc.append(ring)
                    }
                }
                return acc
            }()
            guard layerDataRequestKeys[layer] == requestKey else { return }
            layerShadeData = ShadeLayerData(polygons: polygons)
        case "safety":
            var comps = URLComponents(string: "\(baseURL)/crime-points")!
            comps.queryItems = [
                URLQueryItem(name: "south", value: "\(bounds.south)"),
                URLQueryItem(name: "west",  value: "\(bounds.west)"),
                URLQueryItem(name: "north", value: "\(bounds.north)"),
                URLQueryItem(name: "east",  value: "\(bounds.east)"),
            ]
            guard let url = comps.url,
                  let (data, _) = try? await URLSession.shared.data(for: BrightMapsDeviceIdentity.request(url: url)),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pts = json["points"] as? [[String: Any]] else { return }
            let points = pts.compactMap { p -> CrimeLayerData.Point? in
                guard let lat = p["lat"] as? Double, let lng = p["lng"] as? Double else { return nil }
                return CrimeLayerData.Point(lat: lat, lng: lng, severity: p["severity"] as? String ?? "low")
            }
            guard layerDataRequestKeys[layer] == requestKey else { return }
            layerCrimeData = CrimeLayerData(points: points)
        case "bike":
            var comps = URLComponents(string: "\(baseURL)/bike-infra")!
            comps.queryItems = [
                URLQueryItem(name: "south", value: "\(bounds.south)"),
                URLQueryItem(name: "west",  value: "\(bounds.west)"),
                URLQueryItem(name: "north", value: "\(bounds.north)"),
                URLQueryItem(name: "east",  value: "\(bounds.east)"),
            ]
            guard let url = comps.url,
                  let (data, _) = try? await URLSession.shared.data(for: BrightMapsDeviceIdentity.request(url: url)),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = json["features"] as? [[String: Any]] else { return }
            let paths = features.compactMap { feat -> BikeLayerData.Path? in
                guard let geom = feat["geometry"] as? [String: Any],
                      let coords = geom["coordinates"] as? [[Double]] else { return nil }
                let props = feat["properties"] as? [String: Any] ?? [:]
                let infraType = props["infra_type"] as? String ?? "path"
                return BikeLayerData.Path(coords: coords, type: infraType)
            }
            guard layerDataRequestKeys[layer] == requestKey else { return }
            layerBikeData = BikeLayerData(paths: paths)
        case "aqi":
            let lat = (bounds.south + bounds.north) / 2
            let lng = (bounds.west + bounds.east) / 2
            if let sample = try? await BrightMapsAPI.fetchAQISample(lat: lat, lng: lng) {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                layerAQIData = AQILayerData(samples: [sample])
                weatherData.aqiValue = sample.aqi
                weatherData.aqiLabel = sample.label
            }
        case "rest":
            if !routeRestStops.isEmpty, screenState == .routePreview || screenState == .activeNavigation {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                layerRestStopData = RestStopLayerData(stops: routeRestStops)
                return
            }
            let lat = (bounds.south + bounds.north) / 2
            let lng = (bounds.west + bounds.east) / 2
            if let result = try? await BrightMapsAPI.fetchRestStopsNear(lat: lat, lng: lng, radius: 1200) {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                layerRestStopData = RestStopLayerData(stops: result.stops)
            }
        case "amenities":
            guard FeatureGate.isEnabled(.amenitiesInfrastructureLayer) else {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                layerAmenitiesData = nil
                return
            }
            let amenitiesBounds = MapBounds(south: bounds.south, west: bounds.west, north: bounds.north, east: bounds.east)
            if let result = try? await BrightMapsAPI.fetchAmenitiesLayer(bounds: amenitiesBounds) {
                guard layerDataRequestKeys[layer] == requestKey else { return }
                layerAmenitiesData = RestStopLayerData(stops: result.stops)
            }
        default:
            break
        }
    }
}

// MARK: - Utilities
private func haversineDistance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    let R = 6_371_000.0
    let lat1 = a.latitude  * .pi / 180
    let lat2 = b.latitude  * .pi / 180
    let dLat = (b.latitude  - a.latitude)  * .pi / 180
    let dLon = (b.longitude - a.longitude) * .pi / 180
    let x = sin(dLat/2) * sin(dLat/2)
          + cos(lat1) * cos(lat2) * sin(dLon/2) * sin(dLon/2)
    return R * 2 * atan2(sqrt(x), sqrt(1 - x))
}

extension Notification.Name {
    static let brightMapsDidSignOut = Notification.Name("brightmaps.didSignOut")
    static let brightMapsReplayTooltipTour = Notification.Name("brightmaps.replayTooltipTour")
}
