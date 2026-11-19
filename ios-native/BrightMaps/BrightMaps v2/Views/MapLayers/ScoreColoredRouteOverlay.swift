import Foundation
import SwiftUI
import CoreLocation
import GoogleMaps
import Combine

// Note: SegmentScore is defined in Models/SegmentScore.swift
// Note: RouteColorScheme is defined in AppState.swift

// MARK: - Score-Colored Polyline Data

/// A route segment with associated score data for colored rendering.
struct ScoredRouteSegment: Identifiable, Equatable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let score: SegmentScore
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Score-Colored Route Overlay

/// Manages score-based coloring for route polylines.
/// Works with Google Maps SDK by providing styled polyline segments.
@MainActor
final class ScoreColoredRouteOverlay: ObservableObject {
    
    @Published var segments: [ScoredRouteSegment] = []
    @Published var colorScheme: RouteColorScheme = .comfort
    @Published var isLoading = false
    
    private var routeCoordinates: [CLLocationCoordinate2D] = []
    
    /// Set route coordinates and segment scores.
    func setRoute(coordinates: [CLLocationCoordinate2D], scores: [SegmentScore]) {
        self.routeCoordinates = coordinates
        
        // Distribute scores across coordinate segments
        guard !coordinates.isEmpty, !scores.isEmpty else {
            segments = []
            return
        }
        
        let coordCount = coordinates.count
        let scoreCount = scores.count
        
        // Each segment spans multiple coordinates
        let coordsPerSegment = max(1, (coordCount - 1) / scoreCount)
        
        var result: [ScoredRouteSegment] = []
        
        for (idx, score) in scores.enumerated() {
            let startIdx = idx * coordsPerSegment
            let endIdx = min(startIdx + coordsPerSegment + 1, coordCount)
            
            guard startIdx < coordCount else { break }
            
            let segCoords = Array(coordinates[startIdx..<endIdx])
            if segCoords.count >= 2 {
                result.append(ScoredRouteSegment(
                    id: idx,
                    coordinates: segCoords,
                    score: score
                ))
            }
        }
        
        // Handle remaining coordinates
        if let lastScore = scores.last {
            let coveredCoords = min(scores.count * coordsPerSegment + 1, coordCount)
            if coveredCoords < coordCount {
                let remaining = Array(coordinates[coveredCoords - 1..<coordCount])
                if remaining.count >= 2 {
                    result.append(ScoredRouteSegment(
                        id: scores.count,
                        coordinates: remaining,
                        score: lastScore
                    ))
                }
            }
        }
        
        segments = result
    }
    
    /// Get color for a segment based on current color scheme.
    func color(for segment: ScoredRouteSegment) -> UIColor {
        let score = segment.score
        switch colorScheme {
        case .comfort: return score.primaryColor
        case .shade: return score.shadeColor
        case .safety: return score.safetyColor
        case .noise: return score.noiseColor
        }
    }
    
    /// Draw scored polylines on a Google Maps view.
    /// Returns the created GMSPolyline instances for later cleanup.
    func drawOnMap(_ mapView: GMSMapView, baseZIndex: Int32 = 10) -> [GMSPolyline] {
        var polylines: [GMSPolyline] = []
        
        // Draw casing first (white border)
        let casingPath = GMSMutablePath()
        for segment in segments {
            segment.coordinates.forEach { casingPath.add($0) }
        }
        
        if casingPath.count() >= 2 {
            let casing = GMSPolyline(path: casingPath)
            casing.strokeWidth = 7
            casing.strokeColor = .white
            casing.geodesic = false
            casing.zIndex = baseZIndex - 1
            casing.map = mapView
            polylines.append(casing)
        }
        
        // Draw each segment with its score color
        for segment in segments {
            guard segment.coordinates.count >= 2 else { continue }
            
            let path = GMSMutablePath()
            segment.coordinates.forEach { path.add($0) }
            
            let line = GMSPolyline(path: path)
            line.strokeWidth = 4.4
            line.strokeColor = color(for: segment)
            line.geodesic = false
            line.zIndex = baseZIndex
            line.map = mapView
            polylines.append(line)
        }
        
        return polylines
    }
    
    /// Generate styled spans for a single polyline covering all segments.
    /// Use this with GMSPolyline.spans for gradient-like effect.
    func generateStyledSpans() -> [GMSStyleSpan] {
        var spans: [GMSStyleSpan] = []
        
        for segment in segments {
            let segmentLength = max(1, segment.coordinates.count - 1)
            let style = GMSStrokeStyle.solidColor(color(for: segment))
            spans.append(GMSStyleSpan(style: style, segments: Double(segmentLength)))
        }
        
        return spans
    }
    
    /// Clear all segment data.
    func clear() {
        segments = []
        routeCoordinates = []
    }
}

// MARK: - Fetch Shade Scores

extension ScoreColoredRouteOverlay {
    
    /// Fetch shade scores for a route from the backend.
    func fetchShadeScores(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        routeCoordinates: [CLLocationCoordinate2D]
    ) async throws -> [SegmentScore] {
        isLoading = true
        defer { isLoading = false }
        
        let baseURL = BrightMapsAPI.backendURL()
        guard let url = URL(string: "\(baseURL)/api/v1/shade-score") else {
            throw ScoreError.invalidURL
        }
        
        var request = BrightMapsDeviceIdentity.request(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body: [String: Any] = [
            "origin": [
                "lat": origin.latitude,
                "lng": origin.longitude
            ],
            "destination": [
                "lat": destination.latitude,
                "lng": destination.longitude
            ],
            "route_coordinates": routeCoordinates.map { ["lat": $0.latitude, "lng": $0.longitude] }
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw ScoreError.serverError
        }
        
        let decoder = JSONDecoder()
        let scoreResponse = try decoder.decode(ShadeScoreResponse.self, from: data)
        
        return scoreResponse.segments
    }
}

struct ShadeScoreResponse: Codable {
    let segments: [SegmentScore]
    let overall_shade: Float?
    let timestamp: String?
}

enum ScoreError: Error, LocalizedError {
    case invalidURL
    case serverError
    case decodingError
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid score API URL"
        case .serverError: return "Score server error"
        case .decodingError: return "Failed to decode scores"
        }
    }
}
