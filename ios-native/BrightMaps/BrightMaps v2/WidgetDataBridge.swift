import Foundation
import ActivityKit
import WidgetKit
import os

// MARK: - Widget Data Bridge
/// Writes comfort data to the shared App Group UserDefaults so the WidgetKit
/// extension can read it without an API call.
///
/// SETUP: Add App Group "group.com.brightmaps.app" to BOTH the main app target
/// and the widget extension target in Xcode:
/// Signing & Capabilities > + Capability > App Groups.
struct WidgetDataBridge {
    static let suiteName = "group.com.brightmaps.app"
    private static let widgetKinds = [
        "BrightMapsComfortWidget",
        "BrightMapsShadeForecastWidget",
        "BrightMapsHealthComfortWidget",
        "BrightMapsBestWalkWindowWidget",
        "BrightMapsLiveNavigationWidget",
        "BrightMapsStandByWidget"
    ]

    /// Call this whenever weather/comfort data refreshes (e.g., in AppState.refreshWeather).
    static func updateComfortConditions(
        feelsLikeF: Int,
        uvIndex: Double,
        conditionSummary: String,
        bestWalkWindow: String
    ) {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(feelsLikeF,        forKey: "widget_feelsLikeF")
        defaults.set(uvIndex,           forKey: "widget_uvIndex")
        defaults.set(conditionSummary,  forKey: "widget_conditionSummary")
        defaults.set(bestWalkWindow,    forKey: "widget_bestWalkWindow")
        defaults.synchronize()
        reloadWidgetTimelines()
    }

    @MainActor
    static func writeActiveNavigationState(
        _ state: BrightMapsActivityAttributes.ContentState,
        attributes: BrightMapsActivityAttributes
    ) {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(true, forKey: "widget_nav_active")
        defaults.set(attributes.destination, forKey: "widget_nav_destination")
        defaults.set(attributes.routeComfortLabel, forKey: "widget_nav_route_comfort_label")
        defaults.set(state.nextInstruction, forKey: "widget_nav_next_instruction")
        defaults.set(state.nextInstructionDistance, forKey: "widget_nav_next_instruction_distance")
        defaults.set(state.etaLabel, forKey: "widget_nav_eta")
        defaults.set(state.minutesRemaining, forKey: "widget_nav_minutes_remaining")
        defaults.set(state.distanceRemainingLabel, forKey: "widget_nav_distance_remaining")
        defaults.set(state.liveComfortScore, forKey: "widget_nav_comfort_score")
        defaults.set(state.conditionSummary, forKey: "widget_nav_condition_summary")
        defaults.set(state.aqiValue, forKey: "widget_aqi_value")
        defaults.set(state.aqiLabel, forKey: "widget_nav_aqi_label")
        defaults.set(state.pollenLabel, forKey: "widget_nav_pollen_label")
        defaults.set(state.feelsLikeLabel, forKey: "widget_nav_feels_like")
        defaults.set(state.shadeAvailable, forKey: "widget_nav_shade_available")
        defaults.set(state.shadeStripBuckets, forKey: "widget_nav_shade_buckets")
        if let currentShadePct = state.currentShadePct {
            defaults.set(currentShadePct, forKey: "widget_shade_percent")
        } else {
            defaults.removeObject(forKey: "widget_shade_percent")
        }
        defaults.set(state.topBadgeLabel, forKey: "widget_nav_top_badge_label")
        defaults.set(state.topBadgeIcon, forKey: "widget_nav_top_badge_icon")
        defaults.set(state.topBadgeColorHex, forKey: "widget_nav_top_badge_color")
        defaults.set(state.currentShadePct, forKey: "widget_nav_current_shade_pct")
        defaults.set(state.shadeType, forKey: "widget_nav_shade_type")
        defaults.set(state.isPro, forKey: "widget_nav_is_pro")
        defaults.synchronize()
        reloadWidgetTimelines()
    }

    static func clearActiveNavigationState() {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(false, forKey: "widget_nav_active")
        defaults.set(false, forKey: "widget_nav_shade_available")
        defaults.removeObject(forKey: "widget_nav_current_shade_pct")
        defaults.removeObject(forKey: "widget_nav_shade_buckets")
        defaults.synchronize()
        reloadWidgetTimelines()
    }

    static func writeHealthMetrics(stepsToday: Int, activeCaloriesToday: Int, authorized: Bool) {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(authorized, forKey: "widget_health_authorized")
        if authorized {
            defaults.set(max(0, stepsToday), forKey: "widget_steps_today")
            defaults.set(max(0, activeCaloriesToday), forKey: "widget_active_calories")
        } else {
            defaults.removeObject(forKey: "widget_steps_today")
            defaults.removeObject(forKey: "widget_active_calories")
        }
        defaults.synchronize()
        reloadWidgetTimelines()
    }

    @MainActor
    static func writeCurrentConditions(
        comfort: String,
        shade: String,
        aqi: String,
        pollen: String,
        uv: String
    ) {
        guard FeatureGate.isEnabled(.widgets) else { return }
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.set(comfort, forKey: "widget_comfort_description")
        defaults.set(shade, forKey: "widget_shade_description")
        defaults.set(aqi, forKey: "widget_aqi_description")
        defaults.set(pollen, forKey: "widget_pollen_description")
        defaults.set(uv, forKey: "widget_uv_description")
        defaults.synchronize()
        reloadWidgetTimelines()
    }

    private static func reloadWidgetTimelines() {
        for kind in widgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    /// Build a human-readable best walking window string from an hour (0–23).
    static func bestWalkWindowText(forHour bestHour: Int) -> String {
        let start = bestHour
        let end = bestHour + 2
        let fmt = DateFormatter()
        fmt.dateFormat = "ha"
        var comps = DateComponents()
        comps.hour = start; comps.minute = 0
        let startDate = Calendar.current.date(from: comps) ?? Date()
        comps.hour = end
        let endDate = Calendar.current.date(from: comps) ?? Date()
        return "Best time: \(fmt.string(from: startDate))–\(fmt.string(from: endDate))"
    }
}

// MARK: - Live Activity Bridge
/// Manages the BrightMaps Live Activity during active navigation.
/// Requires ActivityKit (iOS 16.1+) and NSSupportsLiveActivities = YES in Info.plist.

@available(iOS 16.1, *)
@MainActor
final class LiveActivityBridge {
    static let shared = LiveActivityBridge()
    private init() {}

    private let logger = Logger(subsystem: "BrightMaps", category: "LiveActivityBridge")
    private var currentActivity: Activity<BrightMapsActivityAttributes>?

    /// Legacy bridge kept for older call sites. New navigation code uses LiveActivityManager.
    func startActivity(
        destination: String,
        totalDistanceM: Double,
        initialState: BrightMapsActivityAttributes.ContentState
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = BrightMapsActivityAttributes(
            routeId: "legacy-route",
            destination: destination,
            totalDistanceLabel: BrightMapsLiveActivityStateFactory.distanceLabel(miles: totalDistanceM / 1609.344),
            routeComfortScore: initialState.liveComfortScore,
            routeComfortLabel: "Comfortable",
            encodedShadeStrip: "[]",
            travelMode: "walking"
        )
        do {
            currentActivity = try Activity.request(
                attributes: attributes,
                content: .init(state: initialState, staleDate: Date().addingTimeInterval(60))
            )
            WidgetDataBridge.writeActiveNavigationState(initialState, attributes: attributes)
        } catch {
            logger.error("Failed to start Live Activity: \(error.localizedDescription)")
        }
    }

    /// Push a live update when comfort state changes (entering shade, ETA update, etc).
    func updateActivity(state: BrightMapsActivityAttributes.ContentState) {
        guard let activity = currentActivity else { return }
        Task {
            await activity.update(.init(state: state, staleDate: Date().addingTimeInterval(60)))
            WidgetDataBridge.writeActiveNavigationState(state, attributes: activity.attributes)
        }
    }

    /// End the Live Activity when the user arrives.
    func endActivity(finalState: BrightMapsActivityAttributes.ContentState) {
        guard let activity = currentActivity else { return }
        Task {
            await activity.end(
                .init(state: finalState, staleDate: nil),
                dismissalPolicy: .after(Date().addingTimeInterval(30))
            )
            currentActivity = nil
            WidgetDataBridge.clearActiveNavigationState()
        }
    }

    var isActive: Bool { currentActivity != nil }
}
