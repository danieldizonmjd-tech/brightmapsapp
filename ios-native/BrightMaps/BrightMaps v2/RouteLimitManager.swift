import Foundation
import Observation

// Compatibility surface for callers that still query route availability.
// Core route planning is unlimited for every tier.
@Observable
final class RouteLimitManager {
    static let shared = RouteLimitManager()

    private init() {}

    var hasUnlimitedRoutes: Bool { true }
    var hasRoutesRemaining: Bool { true }
    var isAtFreeRouteLimit: Bool { false }
    var routesUsedToday: Int { 0 }
    var routesRemaining: Int { Int.max }

    func recordRouteStarted() {}
}
