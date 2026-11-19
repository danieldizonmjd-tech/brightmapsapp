import Foundation

struct TimeOptimizerRequestPayload: Encodable {
    struct LatLng: Encodable {
        let lat: Double
        let lng: Double
    }

    let origin: LatLng
    let destination: LatLng
    let travelMode: String
    let targetDate: String
    let windowStart: String
    let windowEnd: String
    let intervalMinutes: Int

    enum CodingKeys: String, CodingKey {
        case origin, destination
        case travelMode = "travel_mode"
        case targetDate = "target_date"
        case windowStart = "window_start"
        case windowEnd = "window_end"
        case intervalMinutes = "interval_minutes"
    }
}

struct TimeSlot: Identifiable, Codable, Equatable {
    var id: String { departureTimeLabel }
    let departureTimeLabel: String
    let forecastComfortScore: Int
    let forecastComfortLabel: String
    let conditionsLabel: String
    let isRecommended: Bool

    enum CodingKeys: String, CodingKey {
        case departureTimeLabel = "departure_time_label"
        case forecastComfortScore = "forecast_comfort_score"
        case forecastComfortLabel = "forecast_comfort_label"
        case conditionsLabel = "conditions_label"
        case isRecommended = "is_recommended"
    }
}

struct TimeOptimizerResponse: Codable, Equatable {
    let slots: [TimeSlot]
    let recommendedLabel: String
    let reasoningLabel: String

    enum CodingKeys: String, CodingKey {
        case slots
        case recommendedLabel = "recommended_label"
        case reasoningLabel = "reasoning_label"
    }
}

enum TimeOptimizerMockData {
    static let response = TimeOptimizerResponse(
        slots: [
            TimeSlot(departureTimeLabel: "8:00 AM", forecastComfortScore: 86, forecastComfortLabel: "Excellent", conditionsLabel: "Cooler, useful shade", isRecommended: true),
            TimeSlot(departureTimeLabel: "12:00 PM", forecastComfortScore: 58, forecastComfortLabel: "Comfortable", conditionsLabel: "Peak sun, less forgiving", isRecommended: false),
            TimeSlot(departureTimeLabel: "6:00 PM", forecastComfortScore: 82, forecastComfortLabel: "Very comfortable", conditionsLabel: "Gentler light, easier pace", isRecommended: false)
        ],
        recommendedLabel: "Best time: 8:00 AM",
        reasoningLabel: "Lower sun angle and gentler heat make that window more comfortable."
    )
}
