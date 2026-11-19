import Foundation

// MARK: - FeatureGate — single source of truth for tier access
//
// Tier resolution: `FeatureGate.isEnabled(_:)` returns true when the user is
// covered by a verified StoreKit entitlement, otherwise only for `freeFeatures`.
// Never inline a tier check in a view — always route through this gate.
//
// FREE (always available, no paywall):
//   • comfortTimeline     — basic comfort timeline
//   • routeComfortScore   — the CPCS integer + label on the route card
//   (plus basic A→B routing, MKLocalSearch, and the today-only forecast, which
//    are not gated features — they have no Feature case and are unconditionally on.)
//
// PRO (gated; trial or paid through StoreKit).
//   Routing/shade: shadeRouting, uvRouting, pollenRouting, bestTimeToLeave,
//     forecastRouting, shadeAwareReroute, scenicCanopyMode,
//     enhancedNoiseMinimisingMode, comfortRerouting, liveComfortHUD
//   Transit:       multiModalTransit, comfortAwareTransit, transitRouteAlternatives,
//     transitBikeFirstLastMile, transitLiveNavigation, transitIntermediateStops,
//     transitDepartureTimePicker
//   Search:        googlePlacesAutocomplete, placeDetailCards, routePOISuggestions
//   Layers:        pollenHeatmapOverlay, uvDisplay, pollenDisplay, pollenForecast,
//     bikeInfrastructureLayer, pedestrianInfrastructureLayer, comfortInfrastructureLayer,
//     amenitiesInfrastructureLayer
//   Saved/history: offlineCaching
//   Profiles:      comfortPreferences, pollenSensitivityProfile, fitzpatrickProfile, comfortProfile
//   Widgets/LA:    widgets, liveActivities
//   Forecast/score: walkingForecast, timeOptimizer, routeComfortScoreBreakdown,
//     pathQualityCrossingDetail, pathQualityAvoidancePreferences, departureForecastWidget,
//     departureForecastNotification
//   Other:         restStops, hapticChoreography, homeCityWarming
//
// Account-backed saved routes, saved locations, trip history, and journey
// history are available on Free. HealthKit and preferences remain Pro-only.

enum Feature: CaseIterable {
    case shadeRouting
    case uvRouting
    case pollenRouting
    case comfortTimeline
    case bestTimeToLeave
    case forecastRouting
    case shadeAwareReroute
    case hapticChoreography
    case scenicCanopyMode
    case enhancedNoiseMinimisingMode
    case multiModalTransit
    case comfortAwareTransit

    case googlePlacesAutocomplete
    case placeDetailCards
    case routePOISuggestions

    case shadeOverlay
    case pollenHeatmapOverlay
    case uvDisplay
    case pollenDisplay
    case pollenForecast

    case bikeInfrastructureLayer
    case pedestrianInfrastructureLayer
    case comfortInfrastructureLayer
    case amenitiesInfrastructureLayer

    case savedRoutes
    case savedLocations
    case tripLogbook
    case offlineCaching
    case comfortPreferences
    case pollenSensitivityProfile
    case fitzpatrickProfile

    case widgets
    case liveActivities

    case restStops

    case transitRouteAlternatives
    case transitBikeFirstLastMile
    case transitLiveNavigation
    case transitIntermediateStops
    case transitDepartureTimePicker

    case routeComfortScore
    case routeComfortScoreBreakdown
    case pathQualityCrossingDetail
    case pathQualityAvoidancePreferences
    case comfortRerouting
    case liveComfortHUD
    case journeyHistory
    case departureForecastWidget
    case departureForecastNotification
    case comfortProfile
    case timeOptimizer
    case walkingForecast
    case wanderMode
    case trailShadeFilter
    case homeCityWarming
}

@MainActor
enum FeatureGate {
    static func isEnabled(_ feature: Feature) -> Bool {
        if TierManager.shared.isPaid {
            return true
        }
        return freeFeatures.contains(feature)
    }

    static func isUnlocked(_ feature: Feature) -> Bool {
        isEnabled(feature)
    }

    private static let freeFeatures: Set<Feature> = [
        .comfortTimeline,
        .routeComfortScore,
        .savedRoutes,
        .savedLocations,
        .tripLogbook,
        .journeyHistory,
    ]

    static var shadeRouting: Bool { isEnabled(.shadeRouting) }
    static var hapticChoreography: Bool { isEnabled(.hapticChoreography) }
    static var comfortWidgets: Bool { isEnabled(.widgets) }
    static var healthKitIntegration: Bool { isEnabled(.widgets) }
    static var offlineCaching: Bool { isEnabled(.offlineCaching) }
    static var comfortTimeline: Bool { isEnabled(.comfortTimeline) }
    static var multiLayerOverlay: Bool { isEnabled(.shadeOverlay) }
    static var savedRoutes: Bool { isEnabled(.savedRoutes) }
    static var routeHistory: Bool { isEnabled(.tripLogbook) }
    static var crossDeviceSync: Bool { isEnabled(.savedLocations) }
    static var unlimitedPlacesSearch: Bool { isEnabled(.googlePlacesAutocomplete) }
    static var restStops: Bool { isEnabled(.restStops) }
    static var transitRouteAlternatives: Bool { isEnabled(.transitRouteAlternatives) }
    static var transitBikeFirstLastMile: Bool { isEnabled(.transitBikeFirstLastMile) }
    static var transitLiveNavigation: Bool { isEnabled(.transitLiveNavigation) }
    static var transitIntermediateStops: Bool { isEnabled(.transitIntermediateStops) }
    static var transitDepartureTimePicker: Bool { isEnabled(.transitDepartureTimePicker) }
    static var routeComfortScore: Bool { true }
    static var routeComfortScoreBreakdown: Bool { isEnabled(.routeComfortScoreBreakdown) }
    static var comfortRerouting: Bool { isEnabled(.comfortRerouting) }
    static var liveComfortHUD: Bool { isEnabled(.liveComfortHUD) }
    static var journeyHistory: Bool { isEnabled(.journeyHistory) }
    static var departureForecastWidget: Bool { isEnabled(.departureForecastWidget) }
    static var departureForecastNotification: Bool { isEnabled(.departureForecastNotification) }
    static var comfortProfile: Bool { isEnabled(.comfortProfile) }
    static var timeOptimizer: Bool { isEnabled(.timeOptimizer) }
    static var walkingForecast: Bool { isEnabled(.walkingForecast) }
    static var homeCityWarming: Bool { isEnabled(.homeCityWarming) }
}
