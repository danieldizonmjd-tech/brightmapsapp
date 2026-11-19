import Foundation
import SwiftUI
import CoreLocation

// MARK: - Segment Score

/// Per-segment comfort scores returned by the backend routing API.
/// Each segment represents a portion of the route with environmental quality metrics.
struct SegmentScore: Codable, Identifiable, Equatable, Hashable {
    
    /// Unique segment index (0-based from backend).
    let id: Int
    
    /// Shade coverage (0.0-1.0). Higher = more shaded.
    let shade: Float
    
    /// Safety score (0.0-1.0). Higher = safer.
    let safety: Float
    
    /// Noise level (0.0-1.0). Higher = noisier (inverted for color display).
    let noise: Float
    
    /// Air quality index score (0.0-1.0). Higher = cleaner air.
    let aqi: Float
    
    /// Greenery/canopy coverage (0.0-1.0). Higher = greener.
    let green: Float
    
    /// Overall composite comfort score (0.0-1.0). Higher = more comfortable.
    let composite: Float
    
    // MARK: - Coding Keys
    
    enum CodingKeys: String, CodingKey {
        case id = "segment_index"
        case shade
        case safety
        case noise
        case aqi
        case green
        case composite
    }
    
    // MARK: - Init
    
    init(id: Int, shade: Float, safety: Float, noise: Float, aqi: Float, green: Float, composite: Float) {
        self.id = id
        self.shade = shade
        self.safety = safety
        self.noise = noise
        self.aqi = aqi
        self.green = green
        self.composite = composite
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        // Support both "segment_index" and "id" keys
        if let idx = try? container.decode(Int.self, forKey: .id) {
            id = idx
        } else {
            // Fallback: try alternate key
            let altContainer = try decoder.container(keyedBy: AlternateCodingKeys.self)
            id = try altContainer.decodeIfPresent(Int.self, forKey: .id) ?? 0
        }
        
        shade = try container.decodeIfPresent(Float.self, forKey: .shade) ?? 0.5
        safety = try container.decodeIfPresent(Float.self, forKey: .safety) ?? 0.5
        noise = try container.decodeIfPresent(Float.self, forKey: .noise) ?? 0.5
        aqi = try container.decodeIfPresent(Float.self, forKey: .aqi) ?? 0.5
        green = try container.decodeIfPresent(Float.self, forKey: .green) ?? 0.5
        composite = try container.decodeIfPresent(Float.self, forKey: .composite) ?? 0.5
    }
    
    private enum AlternateCodingKeys: String, CodingKey {
        case id
    }
    
    // MARK: - Color Helpers
    
    /// Primary display color based on composite score.
    var primaryColor: UIColor {
        Self.colorForScore(composite)
    }
    
    /// Color based on shade score only.
    var shadeColor: UIColor {
        Self.colorForScore(shade)
    }
    
    /// Color based on safety score only.
    var safetyColor: UIColor {
        Self.colorForScore(safety)
    }
    
    /// Color based on noise score (inverted — higher noise = worse color).
    var noiseColor: UIColor {
        Self.colorForScore(1.0 - noise)
    }
    
    /// Color based on AQI score.
    var aqiColor: UIColor {
        Self.colorForScore(aqi)
    }
    
    /// Color based on greenery score.
    var greenColor: UIColor {
        Self.colorForScore(green)
    }
    
    /// Convert a 0–1 score to a UIColor. Uses named tokens from UIColor+BrightMaps.
    static func colorForScore(_ score: Float) -> UIColor {
        UIColor.score(score)
    }
    
    /// SwiftUI Color version of primaryColor.
    var primarySwiftUIColor: Color {
        Color(primaryColor)
    }
    
    // MARK: - Labels
    
    /// Human-readable label for the composite score.
    var comfortLabel: String {
        switch composite {
        case 0.8...1.0: return "Excellent"
        case 0.6..<0.8: return "Good"
        case 0.4..<0.6: return "Moderate"
        case 0.25..<0.4: return "Fair"
        default: return "Poor"
        }
    }
    
    /// SF Symbol icon for comfort level.
    var comfortIcon: String {
        switch composite {
        case 0.8...1.0: return "star.fill"
        case 0.6..<0.8: return "hand.thumbsup.fill"
        case 0.4..<0.6: return "minus.circle.fill"
        case 0.25..<0.4: return "exclamationmark.triangle.fill"
        default: return "xmark.circle.fill"
        }
    }
}

// MARK: - Segment Score Response

/// API response wrapper for segment scores.
struct SegmentScoreResponse: Codable {
    let segments: [SegmentScore]
    let overallComposite: Float?
    let timestamp: String?
    
    enum CodingKeys: String, CodingKey {
        case segments
        case overallComposite = "overall_composite"
        case timestamp
    }
}

// MARK: - Route with Segment Scores

/// Extension to associate segment scores with a route.
extension Route {
    /// Compute average composite score across all segments.
    func averageComfortScore(from scores: [SegmentScore]) -> Float {
        guard !scores.isEmpty else { return 0.5 }
        return scores.reduce(0) { $0 + $1.composite } / Float(scores.count)
    }
}

// MARK: - Sample Data

extension SegmentScore {
    /// Sample segment scores for testing/preview.
    static let sample = SegmentScore(id: 0, shade: 0.72, safety: 0.85, noise: 0.35, aqi: 0.70, green: 0.80, composite: 0.75)
    static let samples: [SegmentScore] = [
        SegmentScore(id: 0, shade: 0.85, safety: 0.9, noise: 0.2, aqi: 0.8, green: 0.75, composite: 0.85),
        SegmentScore(id: 1, shade: 0.65, safety: 0.8, noise: 0.35, aqi: 0.7, green: 0.6, composite: 0.7),
        SegmentScore(id: 2, shade: 0.4, safety: 0.6, noise: 0.55, aqi: 0.55, green: 0.45, composite: 0.5),
        SegmentScore(id: 3, shade: 0.25, safety: 0.5, noise: 0.7, aqi: 0.4, green: 0.3, composite: 0.35),
        SegmentScore(id: 4, shade: 0.7, safety: 0.85, noise: 0.25, aqi: 0.75, green: 0.8, composite: 0.78)
    ]
}
