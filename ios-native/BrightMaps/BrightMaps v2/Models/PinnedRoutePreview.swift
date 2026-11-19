// MARK: — Pinned Destination Shade Preview
// Lightweight payload from GET /v1/routes/preview: headline shade stats for a
// long-pressed map pin, shown before the user commits to full routing.

import Foundation
import CoreLocation

struct PinnedRoutePreview: Decodable, Equatable {
    struct StripSegment: Decodable, Equatable {
        let shadeType: String
        let fraction: Double
        let shadePct: Double

        enum CodingKeys: String, CodingKey {
            case shadeType = "shade_type"
            case fraction
            case shadePct = "shade_pct"
        }
    }

    let previewId: String
    let shadePct: Double
    let shadeHeadline: String
    let shadeSegments: [StripSegment]
    let shadeSource: String
    let cpcsLabel: String
    let comfortScore: Int
    let comfortLabel: String
    let distanceLabel: String
    let durationLabel: String
    let bestDepartureLabel: String
    let polyline: [[Double]]
    let city: String

    enum CodingKeys: String, CodingKey {
        case previewId = "preview_id"
        case shadePct = "shade_pct"
        case shadeHeadline = "shade_headline"
        case shadeSegments = "shade_segments"
        case shadeSource = "shade_source"
        case cpcsLabel = "cpcs_label"
        case comfortScore = "comfort_score"
        case comfortLabel = "comfort_label"
        case distanceLabel = "distance_label"
        case durationLabel = "duration_label"
        case bestDepartureLabel = "best_departure_label"
        case polyline
        case city
    }

    /// Shade-strip buckets (0–1 shade fraction per block) for ShadeStripView.
    var stripBuckets: [Double] {
        guard !shadeSegments.isEmpty else { return [] }
        return shadeSegments.map { min(1, max(0, $0.shadePct / 100.0)) }
    }

    /// Preview path as map coordinates ([lng, lat] pairs from the backend).
    var pathCoordinates: [CLLocationCoordinate2D] {
        polyline.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
    }

    /// True when the strip reflects an area average rather than this exact path.
    var isAreaEstimate: Bool { shadeSource == "city_average" }
}
