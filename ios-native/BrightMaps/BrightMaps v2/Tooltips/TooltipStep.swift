import SwiftUI

/// Phases of the first-run coach-mark tour. Each phase fires when the user first
/// reaches that part of the app flow, so the tour is staggered across the journey
/// (home → route planning → live navigation) instead of all at once.
enum TooltipPhase: Int, CaseIterable {
    case initialLoad
    case routePlanning
    case liveNav
}

/// A single coach-mark step. The raw ordering within a phase is defined by
/// `TooltipStep.steps(for:)`. Each step points at a real on-screen element via
/// `.tooltipTarget(_:)`, whose global frame is collected through `TooltipFramesKey`.
enum TooltipStep: Int, CaseIterable, Hashable {
    // Initial load (home screen)
    case searchBar = 0
    case weatherConditions
    case mapLayers
    case exploreOptions
    case profile

    // Route planning (route preview)
    case routeCard
    case routeLineMode
    case startNavigation

    // Live navigation
    case navInstruction
    case navWidgets
    case navControls

    var phase: TooltipPhase {
        switch self {
        case .searchBar, .weatherConditions, .mapLayers, .exploreOptions, .profile:
            return .initialLoad
        case .routeCard, .routeLineMode, .startNavigation:
            return .routePlanning
        case .navInstruction, .navWidgets, .navControls:
            return .liveNav
        }
    }

    static func steps(for phase: TooltipPhase) -> [TooltipStep] {
        allCases.filter { $0.phase == phase }
    }

    var title: String {
        switch self {
        case .searchBar:        return "Search anywhere"
        case .weatherConditions: return "Live conditions"
        case .mapLayers:        return "Map layers"
        case .exploreOptions:   return "Explore"
        case .profile:          return "Your account"
        case .routeCard:        return "Route options"
        case .routeLineMode:    return "Shade or elevation"
        case .startNavigation:  return "Start navigating"
        case .navInstruction:   return "Turn-by-turn"
        case .navWidgets:       return "Live widgets"
        case .navControls:      return "Navigation controls"
        }
    }

    var body: String {
        switch self {
        case .searchBar:
            return "Search any address, place, or landmark to plan a route. Pro unlocks smarter autocomplete."
        case .weatherConditions:
            return "Temperature, air quality, and UV for where you are. Tap for the full comfort forecast."
        case .mapLayers:
            return "Switch map style and Google traffic, transit, or bike layers right on the map."
        case .exploreOptions:
            return "No destination in mind? Browse comfortable routes with Comfort, Trails, Loop, and Wander."
        case .profile:
            return "Manage your subscription, favorites, and settings from your account."
        case .routeCard:
            return "Each card shows time, distance, and the shade breakdown. Tap one to preview it on the map."
        case .routeLineMode:
            return "Tap to switch how the route line is colored: shade type (tree, building, both, exposed) or elevation (uphill, downhill, flat). The key below always matches what's shown."
        case .startNavigation:
            return "Ready to go? Start live, turn-by-turn navigation with comfort guidance."
        case .navInstruction:
            return "Your next turn and the distance to it stay up top as you move."
        case .navWidgets:
            return "Glanceable comfort, shade, and pace widgets. Heart Rate, Steps, and Calories come from Apple Health — look for the small heart icon. Long-press to customize the grid."
        case .navControls:
            return "Recenter the map, see the full route, or end navigation from here."
        }
    }

    /// The element this step points at.
    var target: TooltipStep { self }
}
