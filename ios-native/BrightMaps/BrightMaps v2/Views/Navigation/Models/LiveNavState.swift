import Foundation
import CoreLocation
import Combine

enum RoadType: String {
    case highway
    case arterial
    case street
    case path
}

struct LaneGuidance {
    struct Lane {
        let directions: [LaneDirection]
        let isRecommended: Bool
    }

    enum LaneDirection: String {
        case straight
        case left
        case right
        case slightLeft
        case slightRight
        case uTurn
    }

    let lanes: [Lane]
    let instructionText: String
}

@MainActor
final class LiveNavState: ObservableObject {
    @Published var nextStepInstruction: String = "Continue on route"
    @Published var nextStepDistanceMiles: Double = 0
    @Published var remainingDistanceMiles: Double = 0
    @Published var nextStepManeuverType: ManeuverType = .straight
    @Published var nextStepTowardLabel: String = ""
    @Published var nextStepRoadType: RoadType = .street
    @Published var laneGuidance: LaneGuidance?
    @Published var afterNextStepInstruction: String = ""
    @Published var afterNextStepDistanceMiles: Double = 0

    @Published var estimatedArrivalTime: Date = Date()
    @Published var remainingMinutes: Int = 0
    @Published var plannedPaceMPH: Double = 3.0
    @Published var heatSlowdownActive: Bool = false
    @Published var effortLevel: EffortLevel = .moderate

    @Published var speedMPH: Double = 0
    @Published var headingDegrees: Double = 0
    @Published var cardinalDirection: String = "N"
    @Published var speedHistoryMPH: [Double] = Array(repeating: 0, count: 6)
    @Published var paceClassification: String = "easy"

    @Published var currentElevationFeet: Double = 0
    @Published var currentGradePercent: Double = 0
    @Published var elevationTrendFeet: Double = 0
    @Published var elevationProfileAhead: [Double] = []
    @Published var netElevationChangeFt: Double = 0
    @Published var gradeSeverityLabel: String = "flat"

    @Published var shadePercentRemaining: Double = 0
    @Published var shadeQualityLabel: String = "Live"
    @Published var nextShadedSegmentDistanceMiles: Double = 0
    @Published var shadeSegments: [Double] = []
    @Published var nextShadeTransitionFt: Double = 0
    @Published var shadePrimarySource: ShadeSource = .none
    @Published var shadeDataConfidence: Double = 0
    @Published var currentSegmentBuildingShadePct: Double = 0
    @Published var currentSegmentCanopyShadePct: Double = 0
    @Published var shadeAheadBuildingPct: Double = 0
    @Published var shadeAheadCanopyPct: Double = 0
    @Published var shadeFeaturesAvailable: Bool = false

    var hasUsableShadeData: Bool {
        guard shadeFeaturesAvailable else { return false }
        if shadeDataConfidence > 0 { return true }
        if shadePrimarySource.normalized != .none { return true }
        if currentSegmentBuildingShadePct > 0 || currentSegmentCanopyShadePct > 0 { return true }
        return !shadeSegments.isEmpty
    }

    var hasShadeAhead: Bool {
        guard hasUsableShadeData else { return false }
        let values = shadeSegments.isEmpty ? [shadePercentRemaining] : shadeSegments
        return values.contains { $0 >= 5 }
            || currentSegmentBuildingShadePct >= 5
            || currentSegmentCanopyShadePct >= 5
    }

    var hasRecentHeartRateData: Bool {
        guard heartRateBPM > 0 else { return false }
        guard let date = healthKitLastHeartRateDate else { return healthKitAuthorized }
        return Date().timeIntervalSince(date) <= 5 * 60
    }

    var hasHealthKitSessionEnergyData: Bool {
        healthKitAuthorized && healthKitSessionActiveEnergyCalories > 0
    }

    @Published var temperatureFahrenheit: Double = 0
    @Published var feelsLikeFahrenheit: Double = 0
    @Published var weatherCondition: String = "Clear"
    @Published var weatherSFSymbol: String = "sun.max.fill"
    @Published var uvIndex: Int = 0
    @Published var humidity: Int = 0
    @Published var walkingComfortScore: Int = 7
    @Published var peakHeatWindowActive: Bool = false
    @Published var peakHeatWindowLabel: String = ""
    @Published var windSpeedMPH: Double = 0
    @Published var windDirectionLabel: String = "SW"
    @Published var precipitationAlertMinutes: Int?
    @Published var peakUVIndexAhead: Int = 0
    @Published var peakUVTimeLabel: String = ""
    @Published var dailyHighFahrenheit: Double = 0
    @Published var dailyLowFahrenheit: Double = 0
    @Published var sunriseTime: Date?
    @Published var sunsetTime: Date?
    @Published var weatherComfortScore: Int = 0
    @Published var weatherAttributionLabel: String = "Weather data: Open-Meteo"
    @Published var weatherAttributionURL: String = "https://open-meteo.com/"

    @Published var caloriesBurned: Int = 0
    @Published var projectedTotalCalories: Int = 0
    @Published var activeMinutes: Int = 0
    @Published var metValue: Double = 3.5
    @Published var calorieBurnRatePerMin: Double = 0
    @Published var bodyWeightKg: Double = 75
    @Published var bodyHeightCm: Double = 175
    @Published var ageYears: Int = 30
    @Published var vo2MaxMlKgMin: Double = 0
    @Published var heartRateBPM: Int = 0
    @Published var heartRateZone: Int = 0
    @Published var heartRateZoneLabel: String = ""
    @Published var dailyCalorieGoal: Int = 0
    @Published var healthKitAvailable: Bool = false
    @Published var healthKitAuthorized: Bool = false
    @Published var healthKitStatusLabel: String = "Health off"
    @Published var healthKitActiveEnergyTodayCalories: Int = 0
    @Published var healthKitSessionActiveEnergyCalories: Int = 0
    @Published var healthKitStepsToday: Int = 0
    @Published var healthKitWalkingDistanceMiles: Double = 0
    @Published var healthKitExerciseMinutesToday: Int = 0
    @Published var healthKitSessionExerciseMinutes: Int = 0
    @Published var healthKitStandMinutesToday: Int = 0
    @Published var healthKitBodyMassKg: Double = 0
    @Published var healthKitLastHeartRateDate: Date?
    @Published var cadenceStepsPerMin: Int = 0
    @Published var sessionStepCount: Int = 0
    @Published var detectedActivityMode: DetectedActivityMode = .unknown

    @Published var comfortScore: Int = 0
    @Published var comfortBreakdown: ComfortBreakdown = .init()

    @Published var hydrationOzSinceLastDrink: Double = 0
    @Published var hydrationRecommendedSipOz: Int = 8
    @Published var hydrationTotalIntakeOz: Double = 0
    @Published var hydrationSweatLossOz: Double = 0
    @Published var hydrationDrinkNow: Bool = false
    @Published var hydrationMinutesSinceDrink: Int = 0
    @Published var healthKitWaterIntakeTodayOz: Double = 0

    @Published var canopyPercent: Double = 0
    @Published var canopyQualityLabel: String = "moderate"
    @Published var canopySegmentsAhead: [Double] = []

    @Published var aqiValue: Int = 0
    @Published var aqiCategory: AQICategory = .good
    @Published var pm25: Double = 0
    @Published var ozoneValue: Int = 0
    @Published var pollenLevel: PollenLevel = .low
    @Published var aqiTrendUp: Bool = false

    @Published var nearestStopName: String = ""
    @Published var nearestStopDistanceFt: Double = 0
    @Published var nextTransitArrivalMin: Int = 0
    @Published var nextTransitRoute: String = ""
    @Published var walkTimeToStopMin: Double = 0
    @Published var canMakeTransit: Bool = false
    @Published var transitAfterNextMin: Int = 0
    @Published var transitAgency: String = ""

    @Published var solarElevationDegrees: Double = 0
    @Published var solarAzimuthDegrees: Double = 0
    @Published var sunRelativeToHeading: SunRelativePosition = .ahead
    @Published var sunsetTimeLabel: String = ""
    @Published var shadowLengthLabel: String = ""

    @Published var safetyScore: Int = 0
    @Published var lightingQuality: String = ""
    @Published var footTrafficLevel: String = ""
    @Published var hasSidewalk: Bool = true
    @Published var safetyVerdict: String = ""
    @Published var safetyAlertMessage: String = ""
    @Published var isNighttime: Bool = false

    @Published var sessionStartDate: Date?
    @Published var originName: String = ""
    @Published var destinationName: String = ""
    @Published var completedDistanceMiles: Double = 0

    enum ManeuverType: String {
        case straight
        case turnRight
        case turnLeft
        case slightRight
        case slightLeft
        case sharpRight
        case sharpLeft
        case uTurn
        case arrive
        case depart
        case roundabout
    }

    enum EffortLevel: String {
        case easy
        case moderate
        case hard
        case grueling

        var color: String {
            switch self {
            case .easy: return "#5DCAA5"
            case .moderate: return "#A8D5B0"
            case .hard: return "#F0C060"
            case .grueling: return "#EF9080"
            }
        }
    }

    struct ComfortBreakdown: Equatable {
        var shadeScore: Int = 0
        var heatScore: Int = 0
        var uvScore: Int = 0
        var aqiScore: Int = 0
        var windScore: Int = 0
        var dominantFactor: String = ""
        var verdict: String = ""
    }

    enum AQICategory: String {
        case good
        case moderate
        case sensitiveGroups
        case unhealthy
        case veryUnhealthy
        case hazardous

        var label: String {
            switch self {
            case .good: return "good"
            case .moderate: return "moderate"
            case .sensitiveGroups: return "sensitive groups"
            case .unhealthy: return "unhealthy"
            case .veryUnhealthy: return "very unhealthy"
            case .hazardous: return "hazardous"
            }
        }

        var color: String {
            switch self {
            case .good: return "#5DCAA5"
            case .moderate: return "#A8D5B0"
            case .sensitiveGroups: return "#F0C060"
            case .unhealthy: return "#EF9080"
            case .veryUnhealthy: return "#E24B4A"
            case .hazardous: return "#7A1A1A"
            }
        }
    }

    enum PollenLevel: String {
        case low
        case moderate
        case high
        case veryHigh

        var label: String {
            switch self {
            case .low: return "low"
            case .moderate: return "moderate"
            case .high: return "high"
            case .veryHigh: return "very high"
            }
        }
    }

    enum SunRelativePosition: String {
        case ahead
        case behind
        case leftShoulder
        case rightShoulder
        case overhead

        var advice: String {
            switch self {
            case .ahead: return "sun in face"
            case .behind: return "sun at back"
            case .leftShoulder: return "sun left"
            case .rightShoulder: return "sun right"
            case .overhead: return "sun overhead"
            }
        }
    }
}

extension LiveNavState {
    static var preview: LiveNavState {
        let s = LiveNavState()
        s.nextStepInstruction = "Turn right on Ponce de Leon Ave"
        s.nextStepTowardLabel = "toward Midtown"
        s.nextStepRoadType = .arterial
        s.nextStepDistanceMiles = 0.3
        s.afterNextStepInstruction = "Continue on Ponce de Leon"
        s.afterNextStepDistanceMiles = 0.8
        s.laneGuidance = LaneGuidance(
            lanes: [
                .init(directions: [.straight], isRecommended: false),
                .init(directions: [.right], isRecommended: true),
                .init(directions: [.right], isRecommended: true),
                .init(directions: [.straight], isRecommended: false)
            ],
            instructionText: "use right 2 lanes"
        )
        s.remainingDistanceMiles = 2.1
        s.estimatedArrivalTime = Date().addingTimeInterval(9 * 60)
        s.remainingMinutes = 9
        s.speedMPH = 3.2
        s.headingDegrees = 47
        s.cardinalDirection = "NE"
        s.currentElevationFeet = 892
        s.currentGradePercent = 4.2
        s.elevationProfileAhead = [0.1, 0.3, 0.55, 0.7, 0.85, 1.0, 0.9, 0.7]
        s.netElevationChangeFt = 48
        s.gradeSeverityLabel = "moderate"
        s.shadePercentRemaining = 74
        s.shadeQualityLabel = "Good"
        s.shadeSegments = [85, 90, 92, 20, 15, 88, 78, 80]
        s.shadePrimarySource = .canopy
        s.shadeDataConfidence = 1
        s.shadeFeaturesAvailable = true
        s.nextShadeTransitionFt = 180
        s.temperatureFahrenheit = 94
        s.feelsLikeFahrenheit = 101
        s.weatherSFSymbol = "sun.max.fill"
        s.uvIndex = 9
        s.humidity = 58
        s.walkingComfortScore = 4
        s.peakHeatWindowActive = true
        s.peakHeatWindowLabel = "peak 2-4 PM"
        s.windSpeedMPH = 9
        s.windDirectionLabel = "SW"
        s.weatherComfortScore = 67
        s.precipitationAlertMinutes = 18
        s.peakUVIndexAhead = 10
        s.peakUVTimeLabel = "2:00 PM"
        s.dailyHighFahrenheit = 96
        s.dailyLowFahrenheit = 74
        s.caloriesBurned = 148
        s.projectedTotalCalories = 220
        s.activeMinutes = 18
        s.calorieBurnRatePerMin = 7.2
        s.bodyWeightKg = 75
        s.bodyHeightCm = 175
        s.ageYears = 30
        s.vo2MaxMlKgMin = 42
        s.healthKitAvailable = true
        s.healthKitAuthorized = true
        s.healthKitStatusLabel = "Health connected"
        s.healthKitActiveEnergyTodayCalories = 420
        s.healthKitSessionActiveEnergyCalories = 148
        s.healthKitStepsToday = 6400
        s.healthKitWalkingDistanceMiles = 2.8
        s.healthKitExerciseMinutesToday = 34
        s.healthKitSessionExerciseMinutes = 18
        s.healthKitStandMinutesToday = 420
        s.healthKitBodyMassKg = 75
        s.heartRateBPM = 124
        s.heartRateZone = 2
        s.heartRateZoneLabel = "fat burn"
        s.cadenceStepsPerMin = 104
        s.sessionStepCount = 1880
        s.detectedActivityMode = .walking
        s.comfortScore = 67
        s.comfortBreakdown = .init(
            shadeScore: 74,
            heatScore: 40,
            uvScore: 55,
            aqiScore: 88,
            windScore: 72,
            dominantFactor: "heat",
            verdict: "moderate"
        )
        s.hydrationRecommendedSipOz = 8
        s.hydrationTotalIntakeOz = 24
        s.healthKitWaterIntakeTodayOz = 24
        s.hydrationSweatLossOz = 18
        s.hydrationDrinkNow = true
        s.hydrationMinutesSinceDrink = 12
        s.canopyPercent = 61
        s.canopyQualityLabel = "lush"
        s.canopySegmentsAhead = [80, 85, 60, 20, 10, 75, 90, 88]
        s.aqiValue = 42
        s.aqiCategory = .good
        s.pm25 = 4.1
        s.ozoneValue = 38
        s.pollenLevel = .moderate
        s.nearestStopName = "Oak & 5th"
        s.nearestStopDistanceFt = 280
        s.nextTransitArrivalMin = 3
        s.nextTransitRoute = "Bus 12"
        s.walkTimeToStopMin = 1.8
        s.canMakeTransit = true
        s.transitAfterNextMin = 18
        s.solarElevationDegrees = 34
        s.solarAzimuthDegrees = 212
        s.sunRelativeToHeading = .rightShoulder
        s.shadowLengthLabel = "long"
        s.sunsetTimeLabel = "7:48 PM"
        s.safetyScore = 82
        s.lightingQuality = "well-lit"
        s.footTrafficLevel = "busy"
        s.hasSidewalk = true
        s.safetyVerdict = "safe"
        s.originName = "Current location"
        s.destinationName = "Ponce City Market"
        s.completedDistanceMiles = 0.7
        return s
    }
}
