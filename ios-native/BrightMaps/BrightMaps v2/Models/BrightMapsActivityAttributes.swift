import ActivityKit
import Foundation

struct BrightMapsActivityAttributes: ActivityAttributes {
    let routeId: String
    let destination: String
    let totalDistanceLabel: String
    let routeComfortScore: Int
    let routeComfortLabel: String
    let encodedShadeStrip: String
    let travelMode: String

    public struct ContentState: Codable, Hashable {
        var nextInstruction: String
        var nextInstructionDistance: String
        var followingInstruction: String
        var etaLabel: String
        var minutesRemaining: Int
        var progressFraction: Double
        var distanceRemainingLabel: String

        var liveComfortScore: Int
        var shadeAheadFraction: Double
        var shadeStripBuckets: [Double]
        var shadeSegments: [Double]
        var shadeAvailable: Bool
        var aqiValue: Int
        var aqiLabel: String
        var aqiSeverity: String
        var pollenLabel: String
        var pollenSeverity: String
        var feelsLikeLabel: String
        var heatSeverity: String
        var conditionSummary: String
        var aqiExplanation: String
        var pollenExplanation: String
        var heatExplanation: String

        var rerouteAlertActive: Bool
        var rerouteAlertLabel: String
        var rerouteAlertDetail: String

        var topBadgeLabel: String?
        var topBadgeIcon: String?
        var topBadgeColorHex: String?
        var currentShadePct: Double?
        var shadeType: String?

        var isPro: Bool
    }
}
