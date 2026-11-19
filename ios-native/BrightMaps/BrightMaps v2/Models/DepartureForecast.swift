import Foundation

struct DepartureForecastResponse: Codable, Equatable {
    let routeId: String
    let departureTimeLabel: String
    let forecastComfortScore: Int
    let forecastComfortLabel: String
    let conditionsSummary: String
    let bestWindowLabel: String?
    let worstConditionLabel: String?
    let widgetHeadline: String
    let widgetSubline: String
    let notificationBody: String

    enum CodingKeys: String, CodingKey {
        case routeId = "route_id"
        case departureTimeLabel = "departure_time_label"
        case forecastComfortScore = "forecast_comfort_score"
        case forecastComfortLabel = "forecast_comfort_label"
        case conditionsSummary = "conditions_summary"
        case bestWindowLabel = "best_window_label"
        case worstConditionLabel = "worst_condition_label"
        case widgetHeadline = "widget_headline"
        case widgetSubline = "widget_subline"
        case notificationBody = "notification_body"
    }
}

struct ComfortBadge: Identifiable, Codable, Equatable {
    var id: String { layer }
    let layer: String
    let iconName: String
    let label: String
    let severity: String

    enum CodingKeys: String, CodingKey {
        case layer, label, severity
        case iconName = "icon_name"
    }
}

struct ComfortConditionsResponse: Codable, Equatable {
    let badges: [ComfortBadge]
    let updatedAt: Date
    let liveComfortScore: Int?
    let shadeAheadFraction: Double?
    let shadeStripBuckets: [Double]?
    let aqiValue: Int?
    let aqiLabel: String?
    let aqiSeverity: String?
    let pollenLabel: String?
    let pollenSeverity: String?
    let feelsLikeLabel: String?
    let heatSeverity: String?
    let conditionSummary: String?
    let aqiExplanation: String?
    let pollenExplanation: String?
    let heatExplanation: String?

    enum CodingKeys: String, CodingKey {
        case badges
        case updatedAt = "updated_at"
        case liveComfortScore = "live_comfort_score"
        case shadeAheadFraction = "shade_ahead_fraction"
        case shadeStripBuckets = "shade_strip_buckets"
        case aqiValue = "aqi_value"
        case aqiLabel = "aqi_label"
        case aqiSeverity = "aqi_severity"
        case pollenLabel = "pollen_label"
        case pollenSeverity = "pollen_severity"
        case feelsLikeLabel = "feels_like_label"
        case heatSeverity = "heat_severity"
        case conditionSummary = "condition_summary"
        case aqiExplanation = "aqi_explanation"
        case pollenExplanation = "pollen_explanation"
        case heatExplanation = "heat_explanation"
    }
}

struct ComfortReroutingAlert: Codable, Equatable {
    let triggerLayer: String
    let alertLabel: String
    let detailLabel: String
    let severity: String
    let newRouteAvailable: Bool
    let timeCostLabel: String?

    enum CodingKeys: String, CodingKey {
        case triggerLayer = "trigger_layer"
        case alertLabel = "alert_label"
        case detailLabel = "detail_label"
        case severity
        case newRouteAvailable = "new_route_available"
        case timeCostLabel = "time_cost_label"
    }
}
