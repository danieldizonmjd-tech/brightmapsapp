import Foundation
import SwiftUI
import CoreLocation
import UIKit

// MARK: - Maneuver
enum Maneuver: String, Codable {
    case straight         = "straight"
    case turnLeft         = "turn-left"
    case turnRight        = "turn-right"
    case turnSlightLeft   = "turn-slight-left"
    case turnSlightRight  = "turn-slight-right"
    case turnSharpLeft    = "turn-sharp-left"
    case turnSharpRight   = "turn-sharp-right"
    case uturnLeft        = "uturn-left"
    case uturnRight       = "uturn-right"
    case rampLeft         = "ramp-left"
    case rampRight        = "ramp-right"
    case merge            = "merge"
    case forkLeft         = "fork-left"
    case forkRight        = "fork-right"
    case ferry            = "ferry"
    case roundaboutLeft   = "roundabout-left"
    case roundaboutRight  = "roundabout-right"
    case arrive           = "arrive"
    case depart           = "depart"
    case unknown          = "unknown"

    init(googleString: String) {
        let normalized = googleString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        switch normalized {
        case "turn-left", "left":
            self = .turnLeft
        case "turn-right", "right":
            self = .turnRight
        case "turn-slight-left", "slight-left":
            self = .turnSlightLeft
        case "turn-slight-right", "slight-right":
            self = .turnSlightRight
        case "turn-sharp-left", "sharp-left":
            self = .turnSharpLeft
        case "turn-sharp-right", "sharp-right":
            self = .turnSharpRight
        case "u-turn-left", "uturn-left":
            self = .uturnLeft
        case "u-turn-right", "uturn-right":
            self = .uturnRight
        case "ramp-left":
            self = .rampLeft
        case "ramp-right":
            self = .rampRight
        case "merge":
            self = .merge
        case "fork-left":
            self = .forkLeft
        case "fork-right":
            self = .forkRight
        case "ferry":
            self = .ferry
        case "roundabout-left":
            self = .roundaboutLeft
        case "roundabout-right":
            self = .roundaboutRight
        case "arrive", "arrive-left", "arrive-right":
            self = .arrive
        case "depart":
            self = .depart
        case "straight":
            self = .straight
        default:
            self = Maneuver(rawValue: normalized) ?? .unknown
        }
    }

    var sfSymbol: String {
        switch self {
        case .straight:        return "arrow.up"
        case .turnLeft:        return "arrow.turn.up.left"
        case .turnRight:       return "arrow.turn.up.right"
        case .turnSlightLeft:  return "arrow.up.left"
        case .turnSlightRight: return "arrow.up.right"
        case .turnSharpLeft:   return "arrow.turn.down.left"
        case .turnSharpRight:  return "arrow.turn.down.right"
        case .uturnLeft:       return "arrow.uturn.left"
        case .uturnRight:      return "arrow.uturn.right"
        case .rampLeft:        return "arrow.merge"
        case .rampRight:       return "arrow.merge"
        case .merge:           return "arrow.merge"
        case .forkLeft:        return "arrow.triangle.branch"
        case .forkRight:       return "arrow.triangle.branch"
        case .ferry:           return "ferry"
        case .roundaboutLeft:  return "arrow.uturn.right"
        case .roundaboutRight: return "arrow.uturn.right"
        case .arrive:          return "mappin.circle.fill"
        case .depart:          return "location.circle"
        case .unknown:         return "arrow.up"
        }
    }

    var colorHint: UIColor {
        switch self {
        case .arrive:                               return UIColor.systemGreen
        case .depart:                               return UIColor.systemBlue
        case .ferry:                                return UIColor.systemTeal
        case .roundaboutLeft, .roundaboutRight:     return UIColor.systemPurple
        case .uturnLeft, .uturnRight:               return UIColor.systemOrange
        default:                                    return UIColor.systemBlue
        }
    }
}

// MARK: - RouteStep
struct RouteStep: Identifiable {
    var id: UUID = UUID()
    var instruction: String
    var streetName: String
    var distanceMeters: Int
    var durationSeconds: Int
    var maneuver: Maneuver
    var coordinate: CLLocationCoordinate2D
    var polylineCoords: [CLLocationCoordinate2D] = []
    // Mode-specific
    var travelMode: String = "walking"
    // Transit
    var transitLineName: String?      = nil
    var transitLineColor: String?     = nil
    var transitVehicleType: String?   = nil
    var transitDepartureStop: String? = nil
    var transitArrivalStop: String?   = nil
    var transitNumStops: Int?         = nil
    // Walking
    var isShaded: Bool   = false
    var isSafeZone: Bool = false
    var elevationGainFt: Int = 0
    // Driving — traffic ratio vs free-flow (1.0 = no traffic, >1.0 = delay)
    var trafficRatio: Double = 1.0
    // Live nav enrichment
    var comfortNote: String? = nil
    var upcomingComfortScore: Double? = nil
    var segmentScores: [String: Double] = [:]

    /// Backward-compat helper
    var distanceFeet: Int { Int(Double(distanceMeters) * 3.28084) }
}

// MARK: - Demo Steps (Atlanta BeltLine route)
extension RouteStep {
    static let demoSteps: [RouteStep] = [
        RouteStep(
            instruction: "Head north on",
            streetName: "Edgewood Ave SE",
            distanceMeters: 128,
            durationSeconds: 92,
            maneuver: .straight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769)
        ),
        RouteStep(
            instruction: "Turn left on",
            streetName: "Hurt St NE",
            distanceMeters: 55,
            durationSeconds: 40,
            maneuver: .turnLeft,
            coordinate: CLLocationCoordinate2D(latitude: 33.7530, longitude: -84.3775)
        ),
        RouteStep(
            instruction: "Slight right onto",
            streetName: "BeltLine Eastside Trail",
            distanceMeters: 805,
            durationSeconds: 576,
            maneuver: .turnSlightRight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7548, longitude: -84.3760)
        ),
        RouteStep(
            instruction: "Continue straight on",
            streetName: "Krog Tunnel Path",
            distanceMeters: 158,
            durationSeconds: 113,
            maneuver: .straight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7601, longitude: -84.3644)
        ),
        RouteStep(
            instruction: "Arrive at",
            streetName: "Krog Street Market",
            distanceMeters: 0,
            durationSeconds: 0,
            maneuver: .arrive,
            coordinate: CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607)
        )
    ]
}
