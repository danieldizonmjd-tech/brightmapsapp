import Foundation
import CoreLocation
import GoogleMaps
import Combine

// MARK: - ShadowOverlayController

/// Manages fetching and updating shadow polygon overlays from the backend.
/// Uses async/await for all network operations.
@MainActor
final class ShadowOverlayController: ObservableObject {
    
    // MARK: - Published State
    
    @Published var shadowPolygons: [ShadowPolygon] = []
    @Published var isLoading = false
    @Published var lastError: String?
    
    // MARK: - Private State
    
    private var currentBounds: MapBounds?
    private var lastFetchTime: Date = .distantPast
    private var fetchTask: Task<Void, Never>?
    
    /// Minimum time between fetches (debounce)
    private let fetchDebounceInterval: TimeInterval = 0.8
    
    /// Minimum region change to trigger refetch (in degrees)
    private let significantChangeDelta: Double = 0.002
    
    // MARK: - API
    
    /// Update shadow polygons for the given map region.
    /// Debounces rapid calls and skips if region hasn't changed significantly.
    func updateShadows(for region: MKCoordinateRegion) {
        let newBounds = MapBounds(from: region)
        
        // Skip if bounds haven't changed significantly
        if let current = currentBounds, !boundsChangedSignificantly(from: current, to: newBounds) {
            return
        }
        
        // Cancel any pending fetch
        fetchTask?.cancel()
        
        // Debounce rapid region changes
        fetchTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(fetchDebounceInterval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await fetchShadows(for: newBounds)
        }
    }
    
    /// Update shadows for a specific hour of the day (time-lapse preview).
    func updateShadowsForTime(hour: Int) async {
        guard let bounds = currentBounds else { return }
        await fetchShadows(for: bounds, hour: hour)
    }
    
    /// Force refresh shadows for the current bounds.
    func refreshShadows() async {
        guard let bounds = currentBounds else { return }
        await fetchShadows(for: bounds)
    }
    
    /// Clear all shadow polygons.
    func clearShadows() {
        shadowPolygons = []
        currentBounds = nil
    }
    
    // MARK: - Private Methods
    
    private func fetchShadows(for bounds: MapBounds, hour: Int? = nil) async {
        guard !isLoading else { return }
        
        isLoading = true
        lastError = nil
        currentBounds = bounds
        
        defer { isLoading = false }
        
        do {
            let polygons = try await fetchShadowsFromAPI(bounds: bounds, hour: hour)
            self.shadowPolygons = polygons
            self.lastFetchTime = Date()
        } catch {
            if !Task.isCancelled {
                lastError = error.localizedDescription
            }
        }
    }
    
    private func fetchShadowsFromAPI(bounds: MapBounds, hour: Int?) async throws -> [ShadowPolygon] {
        let baseURL = BrightMapsAPI.backendURL()
        var components = URLComponents(string: "\(baseURL)/api/shadow-map")!
        
        var queryItems = [
            URLQueryItem(name: "south", value: String(format: "%.6f", bounds.south)),
            URLQueryItem(name: "west", value: String(format: "%.6f", bounds.west)),
            URLQueryItem(name: "north", value: String(format: "%.6f", bounds.north)),
            URLQueryItem(name: "east", value: String(format: "%.6f", bounds.east))
        ]
        
        if let hour = hour {
            queryItems.append(URLQueryItem(name: "hour", value: "\(hour)"))
        }
        
        components.queryItems = queryItems
        
        guard let url = components.url else {
            throw ShadowFetchError.invalidURL
        }
        
        let request = BrightMapsDeviceIdentity.request(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw ShadowFetchError.serverError
        }
        
        return try parseGeoJSON(data)
    }
    
    /// Parse GeoJSON response into ShadowPolygon array.
    /// Handles both FeatureCollection and direct geometry formats.
    private func parseGeoJSON(_ data: Data) throws -> [ShadowPolygon] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShadowFetchError.invalidJSON
        }
        
        var polygons: [ShadowPolygon] = []
        
        // Try FeatureCollection format first
        if let features = (json["shadows"] as? [[String: Any]]) ?? (json["features"] as? [[String: Any]]) {
            for feature in features {
                if let polygon = parseShadowFeature(feature) {
                    polygons.append(polygon)
                }
            }
        }
        // Try direct geometry array
        else if let geometries = json["geometries"] as? [[String: Any]] {
            for geometry in geometries {
                if let polygon = parseGeometry(geometry) {
                    polygons.append(polygon)
                }
            }
        }
        
        return polygons
    }
    
    private func parseShadowFeature(_ feature: [String: Any]) -> ShadowPolygon? {
        let geometry = feature["geometry"] as? [String: Any] ?? feature
        return parseGeometry(geometry)
    }
    
    private func parseGeometry(_ geometry: [String: Any]) -> ShadowPolygon? {
        let geometryType = geometry["type"] as? String ?? ""
        
        switch geometryType {
        case "Polygon":
            guard let rings = geometry["coordinates"] as? [[[Double]]] else { return nil }
            return parsePolygonRings(rings)
            
        case "MultiPolygon":
            guard let multiRings = geometry["coordinates"] as? [[[[Double]]]] else { return nil }
            // Flatten to first polygon for simplicity — can be extended
            guard let firstPolygon = multiRings.first else { return nil }
            return parsePolygonRings(firstPolygon)
            
        default:
            // Try direct coordinate array (simple polygon)
            if let coords = (geometry["coordinates"] as? [[[Double]]])?.first {
                return ShadowPolygon(coordinates: coords.compactMap { coord -> CLLocationCoordinate2D? in
                    guard coord.count >= 2 else { return nil }
                    return CLLocationCoordinate2D(latitude: coord[1], longitude: coord[0])
                })
            }
            return nil
        }
    }
    
    private func parsePolygonRings(_ rings: [[[Double]]]) -> ShadowPolygon? {
        guard let exteriorRing = rings.first, exteriorRing.count >= 3 else { return nil }
        
        let coordinates = exteriorRing.compactMap { coord -> CLLocationCoordinate2D? in
            guard coord.count >= 2 else { return nil }
            // GeoJSON is [lng, lat]
            return CLLocationCoordinate2D(latitude: coord[1], longitude: coord[0])
        }
        
        guard coordinates.count >= 3 else { return nil }
        
        // Parse interior rings (holes) if present
        let holes: [[CLLocationCoordinate2D]] = rings.dropFirst().compactMap { ring in
            let holeCoords = ring.compactMap { coord -> CLLocationCoordinate2D? in
                guard coord.count >= 2 else { return nil }
                return CLLocationCoordinate2D(latitude: coord[1], longitude: coord[0])
            }
            return holeCoords.count >= 3 ? holeCoords : nil
        }
        
        return ShadowPolygon(coordinates: coordinates, holes: holes)
    }
    
    private func boundsChangedSignificantly(from old: MapBounds, to new: MapBounds) -> Bool {
        let delta = significantChangeDelta
        return abs(old.south - new.south) > delta ||
               abs(old.north - new.north) > delta ||
               abs(old.west - new.west) > delta ||
               abs(old.east - new.east) > delta
    }
}

// MARK: - Supporting Types

struct ShadowPolygon: Identifiable, Equatable {
    let id = UUID()
    let coordinates: [CLLocationCoordinate2D]
    let holes: [[CLLocationCoordinate2D]]
    
    init(coordinates: [CLLocationCoordinate2D], holes: [[CLLocationCoordinate2D]] = []) {
        self.coordinates = coordinates
        self.holes = holes
    }
    
    static func == (lhs: ShadowPolygon, rhs: ShadowPolygon) -> Bool {
        lhs.id == rhs.id
    }
    
    /// Convert to GMSPath for Google Maps rendering.
    func toGMSPath() -> GMSMutablePath {
        let path = GMSMutablePath()
        for coord in coordinates {
            path.add(coord)
        }
        return path
    }
    
    /// Convert holes to GMSPath array.
    func holesToGMSPaths() -> [GMSMutablePath] {
        holes.map { holeCoords in
            let path = GMSMutablePath()
            holeCoords.forEach { path.add($0) }
            return path
        }
    }
}

// Note: MapBounds and RouteColorScheme are defined in AppState.swift

// MARK: - MapBounds Extension for MKCoordinateRegion

extension MapBounds {
    init(from region: MKCoordinateRegion) {
        let center = region.center
        let span = region.span
        self.init(
            south: center.latitude - span.latitudeDelta / 2,
            west: center.longitude - span.longitudeDelta / 2,
            north: center.latitude + span.latitudeDelta / 2,
            east: center.longitude + span.longitudeDelta / 2
        )
    }
}

/// MapKit coordinate region compatibility shim for use with Google Maps.
struct MKCoordinateRegion {
    let center: CLLocationCoordinate2D
    let span: MKCoordinateSpan
    
    init(center: CLLocationCoordinate2D, span: MKCoordinateSpan) {
        self.center = center
        self.span = span
    }
    
    /// Create from Google Maps camera position.
    init(from camera: GMSCameraPosition, mapBounds: GMSCoordinateBounds) {
        let center = camera.target
        let latDelta = mapBounds.northEast.latitude - mapBounds.southWest.latitude
        let lngDelta = mapBounds.northEast.longitude - mapBounds.southWest.longitude
        self.center = center
        self.span = MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lngDelta)
    }
}

struct MKCoordinateSpan {
    let latitudeDelta: Double
    let longitudeDelta: Double
}

enum ShadowFetchError: Error, LocalizedError {
    case invalidURL
    case serverError
    case invalidJSON
    case cancelled
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid shadow map URL"
        case .serverError: return "Shadow map server error"
        case .invalidJSON: return "Invalid shadow data format"
        case .cancelled: return "Request cancelled"
        }
    }
}
