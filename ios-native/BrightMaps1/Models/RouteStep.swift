import Foundation
import SwiftUI
import CoreLocation

// MARK: - Maneuver
enum Maneuver: String, Codable {
    case straight, turnLeft, turnRight, slightLeft, slightRight, arrive

    var sfSymbol: String {
        switch self {
        case .straight:    return "arrow.up"
        case .turnLeft:    return "arrow.turn.up.left"
        case .turnRight:   return "arrow.turn.up.right"
        case .slightLeft:  return "arrow.up.left"
        case .slightRight: return "arrow.up.right"
        case .arrive:      return "mappin.circle.fill"
        }
    }
}

// MARK: - RouteStep
struct RouteStep: Identifiable {
    var id: UUID
    var instruction: String
    var streetName: String
    var distanceFeet: Int
    var maneuver: Maneuver
    var coordinate: CLLocationCoordinate2D
}

// MARK: - Demo Steps (Atlanta BeltLine route)
extension RouteStep {
    static let demoSteps: [RouteStep] = [
        RouteStep(
            id: UUID(),
            instruction: "Head north on",
            streetName: "Edgewood Ave SE",
            distanceFeet: 420,
            maneuver: .straight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769)
        ),
        RouteStep(
            id: UUID(),
            instruction: "Turn left on",
            streetName: "Hurt St NE",
            distanceFeet: 180,
            maneuver: .turnLeft,
            coordinate: CLLocationCoordinate2D(latitude: 33.7530, longitude: -84.3775)
        ),
        RouteStep(
            id: UUID(),
            instruction: "Slight right onto",
            streetName: "BeltLine Eastside Trail",
            distanceFeet: 2640,
            maneuver: .slightRight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7548, longitude: -84.3760)
        ),
        RouteStep(
            id: UUID(),
            instruction: "Continue straight on",
            streetName: "Krog Tunnel Path",
            distanceFeet: 520,
            maneuver: .straight,
            coordinate: CLLocationCoordinate2D(latitude: 33.7601, longitude: -84.3644)
        ),
        RouteStep(
            id: UUID(),
            instruction: "Arrive at",
            streetName: "Krog Street Market",
            distanceFeet: 0,
            maneuver: .arrive,
            coordinate: CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607)
        )
    ]
}
