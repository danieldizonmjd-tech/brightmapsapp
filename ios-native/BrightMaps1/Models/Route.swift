import Foundation
import SwiftUI
import CoreLocation

// MARK: - RouteType
enum RouteType: String, Codable, CaseIterable {
    case greenest, fastest, shadiest

    var displayName: String {
        switch self {
        case .greenest:  return "Greenest"
        case .fastest:   return "Fastest"
        case .shadiest:  return "Most Shade"
        }
    }

    var accentColor: Color {
        switch self {
        case .greenest:  return .forestGreen
        case .fastest:   return .brightAmber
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

// MARK: - Route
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
    var isRecommended: Bool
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
            shadeScore: 68,
            aqiScore: 38,
            noiseScore: 22,
            greenScore: 82,
            isRecommended: true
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
            isRecommended: false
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
            isRecommended: false
        )
    ]
}
