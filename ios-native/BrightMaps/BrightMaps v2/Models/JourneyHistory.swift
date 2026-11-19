import Foundation

struct JourneyPreview: Identifiable, Codable, Equatable {
    var id: String?
    let completedAtLabel: String
    let destinationLabel: String
    let originLabel: String?
    let comfortScore: Int
    let comfortLabel: String
    let durationLabel: String
    let travelModeIcon: String

    enum CodingKeys: String, CodingKey {
        case id
        case completedAtLabel = "completed_at_label"
        case destinationLabel = "destination_label"
        case originLabel = "origin_label"
        case comfortScore = "comfort_score"
        case comfortLabel = "comfort_label"
        case durationLabel = "duration_label"
        case travelModeIcon = "travel_mode_icon"
    }
}

struct JourneySummaryResponse: Codable, Equatable {
    let periodLabel: String
    let tripCount: Int
    let tripCountLabel: String
    let totalDistanceLabel: String
    let totalDurationLabel: String
    let avgComfortScore: Int
    let avgComfortLabel: String
    let shadedDistanceLabel: String
    let shadedPctLabel: String
    let greenSpaceLabel: String
    let aqiAvoidedCount: Int
    let aqiAvoidedLabel: String
    let bestComfortJourney: JourneyPreview?
    let narrative: String
    let streakLabel: String?

    enum CodingKeys: String, CodingKey {
        case periodLabel = "period_label"
        case tripCount = "trip_count"
        case tripCountLabel = "trip_count_label"
        case totalDistanceLabel = "total_distance_label"
        case totalDurationLabel = "total_duration_label"
        case avgComfortScore = "avg_comfort_score"
        case avgComfortLabel = "avg_comfort_label"
        case shadedDistanceLabel = "shaded_distance_label"
        case shadedPctLabel = "shaded_pct_label"
        case greenSpaceLabel = "green_space_label"
        case aqiAvoidedCount = "aqi_avoided_count"
        case aqiAvoidedLabel = "aqi_avoided_label"
        case bestComfortJourney = "best_comfort_journey"
        case narrative
        case streakLabel = "streak_label"
    }
}

struct JourneyListResponse: Codable {
    let journeys: [JourneyPreview]
    let page: Int
    let pageSize: Int
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case journeys, page
        case pageSize = "page_size"
        case hasMore = "has_more"
    }
}

enum JourneyHistoryMockData {
    static let preview = JourneyPreview(
        id: "mock",
        completedAtLabel: "Tuesday, 3:14 PM",
        destinationLabel: "Grant Park",
        originLabel: "Home",
        comfortScore: 78,
        comfortLabel: "Very comfortable",
        durationLabel: "About 28 minutes",
        travelModeIcon: "figure.walk"
    )

    static let summary = JourneySummaryResponse(
        periodLabel: "This month",
        tripCount: 12,
        tripCountLabel: "12 walks",
        totalDistanceLabel: "18.4 miles",
        totalDurationLabel: "About 6 hours",
        avgComfortScore: 74,
        avgComfortLabel: "Very comfortable",
        shadedDistanceLabel: "11 miles in shade",
        shadedPctLabel: "60% of your walking was shaded",
        greenSpaceLabel: "Passed through 8 green routes",
        aqiAvoidedCount: 2,
        aqiAvoidedLabel: "Avoided 2 high-pollution stretches",
        bestComfortJourney: preview,
        narrative: "This month, you covered 18.4 miles, with most of your route time in shade. Your most comfortable trip was to Grant Park.",
        streakLabel: "5-day walking streak"
    )
}
