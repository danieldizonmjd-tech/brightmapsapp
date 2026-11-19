import Foundation
import CoreLocation
import SwiftUI

// MARK: - RouteProgress
struct RouteProgress: Equatable {
    let currentStepIndex: Int
    let currentStep: RouteStep
    let nextStep: RouteStep?
    let lookaheadSteps: [RouteStep]             // up to 3 steps after current
    let distanceToNextTurn: CLLocationDistance   // meters
    let totalDistanceRemaining: CLLocationDistance
    let estimatedTimeRemaining: TimeInterval
    let isOffRoute: Bool
    let currentSpeed: CLLocationSpeed
    let currentAccuracyMeters: Double            // GPS horizontal accuracy
    let comfortScore: Double                     // 0.0–1.0
    let shadePercentageRemaining: Double         // 0.0–1.0 (walking only)
    let elevationProfile: [Int]                  // ft gain per remaining step (walking/cycling)

    static func == (lhs: RouteProgress, rhs: RouteProgress) -> Bool {
        lhs.currentStepIndex == rhs.currentStepIndex
            && lhs.currentStep.id == rhs.currentStep.id
            && lhs.nextStep?.id == rhs.nextStep?.id
            && lhs.lookaheadSteps.map(\.id) == rhs.lookaheadSteps.map(\.id)
            && abs(lhs.distanceToNextTurn - rhs.distanceToNextTurn) < 1
            && abs(lhs.totalDistanceRemaining - rhs.totalDistanceRemaining) < 1
            && abs(lhs.estimatedTimeRemaining - rhs.estimatedTimeRemaining) < 1
            && lhs.isOffRoute == rhs.isOffRoute
            && abs(lhs.currentSpeed - rhs.currentSpeed) < 0.1
            && abs(lhs.currentAccuracyMeters - rhs.currentAccuracyMeters) < 2
            && abs(lhs.comfortScore - rhs.comfortScore) < 0.001
            && abs(lhs.shadePercentageRemaining - rhs.shadePercentageRemaining) < 0.001
            && lhs.elevationProfile == rhs.elevationProfile
    }
}

// MARK: - ShadeSegment
struct ShadeSegment: Identifiable, Codable {
    let id: UUID
    let startCoordinate: CLLocationCoordinate2D
    let endCoordinate: CLLocationCoordinate2D
    let shadeLevel: Double        // 0.0 (full sun) → 1.0 (full shade)
    let shadeSource: ShadeSource
    let validUntil: Date

    enum CodingKeys: String, CodingKey {
        case id
        case startLat, startLng, endLat, endLng
        case shadeLevel, shadeSource, validUntil
    }

    init(id: UUID = UUID(), start: CLLocationCoordinate2D, end: CLLocationCoordinate2D,
         shadeLevel: Double, shadeSource: ShadeSource, validUntil: Date) {
        self.id = id
        self.startCoordinate = start
        self.endCoordinate = end
        self.shadeLevel = shadeLevel
        self.shadeSource = shadeSource
        self.validUntil = validUntil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        let startLat = try c.decode(Double.self, forKey: .startLat)
        let startLng = try c.decode(Double.self, forKey: .startLng)
        let endLat = try c.decode(Double.self, forKey: .endLat)
        let endLng = try c.decode(Double.self, forKey: .endLng)
        startCoordinate = CLLocationCoordinate2D(latitude: startLat, longitude: startLng)
        endCoordinate   = CLLocationCoordinate2D(latitude: endLat,   longitude: endLng)
        shadeLevel  = try c.decode(Double.self, forKey: .shadeLevel)
        shadeSource = try c.decode(ShadeSource.self, forKey: .shadeSource)
        validUntil  = try c.decode(Date.self,   forKey: .validUntil)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(startCoordinate.latitude,  forKey: .startLat)
        try c.encode(startCoordinate.longitude, forKey: .startLng)
        try c.encode(endCoordinate.latitude,    forKey: .endLat)
        try c.encode(endCoordinate.longitude,   forKey: .endLng)
        try c.encode(shadeLevel,  forKey: .shadeLevel)
        try c.encode(shadeSource, forKey: .shadeSource)
        try c.encode(validUntil,  forKey: .validUntil)
    }
}

enum ShadeSource: String, Codable, CaseIterable {
    case building
    case tree
    case awning
    case canopy
    case mixed
    case none

    var displayLabel: String {
        switch normalized {
        case .building: return "buildings"
        case .canopy: return "canopy"
        case .mixed: return "mixed"
        case .none: return "exposed"
        case .tree: return "canopy"
        case .awning: return "buildings"
        }
    }

    var sfSymbol: String {
        switch normalized {
        case .building: return "building.2.fill"
        case .canopy, .tree: return "leaf.fill"
        case .mixed: return "sun.haze.fill"
        case .none: return "sun.max.fill"
        case .awning: return "building.2.fill"
        }
    }

    var normalized: ShadeSource {
        switch self {
        case .tree: return .canopy
        case .awning: return .building
        default: return self
        }
    }
}

// MARK: - NavigationState (for NavigationSessionManager)
enum NavigationState: Equatable {
    case idle
    case loading
    case navigating(progress: RouteProgress)
    case rerouting
    case arrived
    case error(message: String)

    static func == (lhs: NavigationState, rhs: NavigationState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.loading, .loading),
             (.rerouting, .rerouting), (.arrived, .arrived): return true
        case (.navigating(let left), .navigating(let right)):
            return left == right
        case (.error(let a), .error(let b)): return a == b
        default: return false
        }
    }

    var progress: RouteProgress? {
        if case .navigating(let progress) = self {
            return progress
        }
        return nil
    }

    var isRerouting: Bool {
        if case .rerouting = self {
            return true
        }
        return false
    }
}

// MARK: - ShadeRerouteSuggestion
struct ShadeRerouteSuggestion: Identifiable {
    let id = UUID()
    let alternativeRouteId: String
    let additionalTimeSeconds: Int
    let additionalShade: Double   // fractional, e.g. 0.22 = +22%
    let message: String
    /// The real replacement route — without this, accepting the suggestion
    /// had nothing to apply.
    let segments: [NavSegmentScore]
}

// MARK: - Distance formatting helpers
extension CLLocationDistance {
    var navFormatted: String {
        if Locale.current.measurementSystem == .metric {
            if self < 50  { return "\(Int(self.rounded())) m" }
            if self < 1000 { return "\(Int((self / 10).rounded()) * 10) m" }
            let km = self / 1000
            return String(format: "%.1f km", km)
        }

        let feet = self * 3.28084
        if feet < 1000 {
            let rounded = Int((feet / 50).rounded()) * 50
            return "\(max(50, rounded)) ft"
        }
        let miles = self / 1609.34
        return String(format: "%.1f mi", miles)
    }

    var mileFormatted: String {
        if Locale.current.measurementSystem == .metric {
            if self < 1000 { return "\(Int(self.rounded())) m" }
            return String(format: "%.1f km", self / 1000)
        }

        let miles = self / 1609.34
        if miles < 0.1 { return "\(Int((self * 3.28084).rounded())) ft" }
        if miles < 10  { return String(format: "%.1f mi", miles) }
        return "\(Int(miles.rounded())) mi"
    }
}

extension TimeInterval {
    var etaFormatted: String {
        let now = Date()
        let arrival = now.addingTimeInterval(self)
        let fmt = DateFormatter()
        fmt.dateFormat = "h:mm a"
        return fmt.string(from: arrival)
    }

    var durationFormatted: String {
        let mins = Int(self / 60)
        if mins < 60 { return "\(mins) min" }
        let hrs = mins / 60
        let rem = mins % 60
        return rem == 0 ? "\(hrs) hr" : "\(hrs) hr \(rem) min"
    }
}
