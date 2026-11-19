import Foundation
import CoreLocation
import Combine

@MainActor
final class NavigationHUDViewModel: ObservableObject {
    private var sessionStartDate: Date?
    private var navState: LiveNavState?
    private var hydrationTimer: Timer?
    private var solarTimer: Timer?
    private var weatherRefreshTimer: Timer?
    private var shadeRefreshTimer: Timer?
    private var backgroundWeatherObserver: NSObjectProtocol?
    private var healthAuthorizationObserver: NSObjectProtocol?
    private var lastKnownLocation: CLLocation?
    // Weak ref captured from sync() so the weather timer/background observer
    // below can ask for a live location at fire-time instead of replaying
    // whatever lastKnownLocation happened to be during the last sync() call
    // — which can be many minutes stale if the user stopped moving or the
    // app is backgrounded (sync() isn't called while backgrounded at all).
    private weak var cachedLocationManager: LocationManager?
    private var lastWeatherFetchLocation: CLLocation?
    private var lastWeatherFetchAt: Date = .distantPast
    private var lastWorkoutRouteLocation: CLLocation?
    private var lastDrinkDate: Date = Date()
    private var totalIntakeOz: Double = 0
    private let healthKitManager = HealthKitManager()
    private let healthKitService = HealthKitService()
    private let liveWeatherManager = LiveWeatherManager()
    private let motionManager = MotionManager()
    private let liveActivityManager = LiveActivityManager()
    private let workoutManager = WorkoutSessionManager()
    private let shadeAPIClient = ShadeAPIClient()
    private var activeShadeRouteID: UUID?
    private var lastShadeResponse: ShadeRouteResponse?
    var routeSegments: [RouteSegment] = []
    private(set) var currentSegmentIndex: Int = 0

    func startNavigation(navState: LiveNavState) {
        self.navState = navState
        sessionStartDate = Date()
        lastDrinkDate = Date()
        navState.sessionStartDate = sessionStartDate
        navState.estimatedArrivalTime = Date()
        startHydrationTracking()
        startSolarTracking()
        healthKitManager.startSession(navState: navState)
        healthKitService.startLiveUpdates(navState: navState, sessionStartDate: sessionStartDate ?? Date())
        startHealthAuthorizationObserver(navState: navState)
        motionManager.startMotionTracking(navState: navState)
        Task { await workoutManager.startWorkout() }
        BackgroundSessionManager.scheduleNavigationTask()
        startBackgroundWeatherObserver(navState: navState)
    }

    func stopNavigation() {
        let stoppedState = navState
        healthKitManager.stopSession()
        healthKitService.stopLiveUpdates()
        motionManager.stopMotionTracking()
        liveActivityManager.endActivity()
        stopShadeRefresh()
        routeSegments.removeAll()
        currentSegmentIndex = 0
        activeShadeRouteID = nil
        lastShadeResponse = nil
        weatherRefreshTimer?.invalidate()
        weatherRefreshTimer = nil
        if let backgroundWeatherObserver {
            NotificationCenter.default.removeObserver(backgroundWeatherObserver)
            self.backgroundWeatherObserver = nil
        }
        if let healthAuthorizationObserver {
            NotificationCenter.default.removeObserver(healthAuthorizationObserver)
            self.healthAuthorizationObserver = nil
        }
        sessionStartDate = nil
        navState = nil
        hydrationTimer?.invalidate()
        hydrationTimer = nil
        solarTimer?.invalidate()
        solarTimer = nil
        lastWorkoutRouteLocation = nil

        if let stoppedState {
            Task {
                let distance = max(0, stoppedState.completedDistanceMiles)
                guard distance >= 0.05 || stoppedState.caloriesBurned > 0 else {
                    workoutManager.discardWorkout()
                    return
                }
                _ = await workoutManager.endWorkout(
                    totalCalories: Double(stoppedState.caloriesBurned),
                    totalDistanceMeters: distance * 1609.34
                )
            }
        }
    }

    func logDrink(navState stateOverride: LiveNavState? = nil, oz: Int = 8) {
        lastDrinkDate = Date()
        totalIntakeOz += Double(oz)
        let targetState = stateOverride ?? navState
        targetState?.hydrationTotalIntakeOz = totalIntakeOz
        targetState?.hydrationDrinkNow = false
        targetState?.hydrationOzSinceLastDrink = 0
        targetState?.hydrationMinutesSinceDrink = 0
        Task { await BrightMapsHealthStore.shared.writeWaterIntake(ounces: Double(oz)) }
    }

    func sync(
        navState: LiveNavState,
        appState: AppState,
        locationManager: LocationManager,
        sessionManager: NavigationSessionManager,
        currentStreetName: String?
    ) {
        self.navState = navState
        if sessionStartDate == nil {
            sessionStartDate = Date()
            navState.sessionStartDate = sessionStartDate
        }
        healthKitService.updateSessionStartDate(sessionStartDate)
        let progress = sessionManager.progress
        let route = appState.selectedRoute
        let currentStep = progress?.currentStep
            ?? appState.activeRouteSteps[safe: appState.currentStepIndex]
            ?? route?.steps[safe: appState.currentStepIndex]
        let currentIndex = progress?.currentStepIndex ?? appState.currentStepIndex
        lastKnownLocation = locationManager.userLocation
        cachedLocationManager = locationManager
        navState.originName = appState.customOrigin?.name ?? "Current location"
        navState.destinationName = appState.selectedDestination?.name ?? "Destination"

        navState.nextStepInstruction = instructionText(for: currentStep, state: sessionManager.state)
        navState.nextStepDistanceMiles = max(0, (progress?.distanceToNextTurn ?? Double(currentStep?.distanceMeters ?? 0)) / Units.metersPerMile)
        navState.remainingDistanceMiles = max(0, (progress?.totalDistanceRemaining ?? ((route?.distanceMiles ?? 0) * Units.metersPerMile)) / Units.metersPerMile)
        navState.nextStepManeuverType = maneuverType(for: currentStep?.maneuver ?? .straight)
        navState.nextStepTowardLabel = towardLabel(for: currentStep)
        navState.nextStepRoadType = roadType(for: currentStep)
        let allSteps = !appState.activeRouteSteps.isEmpty ? appState.activeRouteSteps : (route?.steps ?? [])
        let afterStep = allSteps[safe: currentIndex + 1]
        navState.afterNextStepInstruction = afterStep == nil ? "" : instructionText(for: afterStep, state: sessionManager.state)
        navState.afterNextStepDistanceMiles = max(0, Double(afterStep?.distanceMeters ?? 0) / Units.metersPerMile)
        navState.laneGuidance = nil

        configureShadeRouteIfNeeded(route: route, currentIndex: currentIndex, navState: navState)
        if let location = locationManager.userLocation {
            advanceSegmentIfNeeded(userLocation: location.coordinate, navState: navState)
        }

        let remainingSeconds = transitRemainingSecondsIfAvailable(route: route, mode: appState.travelMode)
            ?? reliableRemainingSeconds(route: route, progress: progress)
        navState.remainingMinutes = max(0, Int((remainingSeconds / 60).rounded(.up)))
        navState.estimatedArrivalTime = Date().addingTimeInterval(max(0, remainingSeconds))
        appState.navigationRemainingMinutes = navState.remainingMinutes
        appState.navigationRemainingDistanceMiles = navState.remainingDistanceMiles

        let locationSpeed = max(0, locationManager.userLocation?.speed ?? 0)
        let gpsSpeedMPH = max(0, (progress?.currentSpeed ?? locationSpeed) * 2.237)
        if navState.cadenceStepsPerMin > 0, navState.speedMPH > 0, gpsSpeedMPH < 3.0 {
            navState.speedMPH = navState.speedMPH
        } else {
            navState.speedMPH = gpsSpeedMPH
        }
        updateSpeedHistory(navState)

        let heading = resolvedHeading(appState: appState, locationManager: locationManager)
        navState.headingDegrees = heading
        navState.cardinalDirection = cardinalDirection(from: heading)

        updateElevation(navState: navState, route: route, progress: progress, location: locationManager.userLocation, currentStep: currentStep)
        updateShade(
            navState: navState,
            route: route,
            progress: progress,
            steps: appState.activeRouteSteps,
            currentIndex: currentIndex,
            navShadeSegments: sessionManager.shadeSegments,
            telemetryAvailable: sessionManager.shadeTelemetryAvailable
        )
        refreshWeatherIfNeeded(navState: navState, location: locationManager.userLocation)
        updateCalories(navState: navState, appState: appState)
        updateRouteIntelligence(navState: navState, route: route, progress: progress, steps: appState.activeRouteSteps, currentIndex: currentIndex, mode: appState.travelMode)
        applyBackendPayload(navState: navState, payload: sessionManager.latestLivePayload)
        updateWeatherDerivedFlags(navState)
        updateCompletedDistance(navState: navState, route: route, progress: progress)
        updateHydration()
        updateSolarPosition(location: lastKnownLocation)
        updateWorkoutRouteIfNeeded(location: locationManager.userLocation)
        syncLiveActivity(navState: navState, appState: appState)

        if let currentStreetName, !currentStreetName.isEmpty, navState.nextStepInstruction.isEmpty {
            navState.nextStepInstruction = "Continue on \(currentStreetName)"
        }
    }

    private func reliableRemainingSeconds(route: Route?, progress: RouteProgress?) -> TimeInterval {
        guard let route else { return max(0, progress?.estimatedTimeRemaining ?? 0) }

        let plannedSeconds = TimeInterval(max(1, route.durationMinutes) * 60)
        guard let progress else { return plannedSeconds }

        let totalMeters = max(1, route.distanceMiles * Units.metersPerMile)
        let remainingMeters = max(0, progress.totalDistanceRemaining)
        let distanceRatio = min(1, remainingMeters / totalMeters)
        let durationScaledToDistance = plannedSeconds * distanceRatio
        let liveEstimate = max(0, progress.estimatedTimeRemaining)

        let estimateIsImplausiblyLow = remainingMeters > 160
            && durationScaledToDistance > 90
            && liveEstimate <= 60
        return estimateIsImplausiblyLow ? durationScaledToDistance : liveEstimate
    }

    private func instructionText(for step: RouteStep?, state: NavigationState) -> String {
        if state.isRerouting { return "Rerouting" }
        guard let step else { return "Continue on route" }

        let instruction = step.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let street = abbreviatedStreet(step.streetName)
        if !instruction.isEmpty {
            return instruction
        }

        switch step.maneuver {
        case .turnRight, .rampRight, .forkRight:
            return street.isEmpty ? "Turn right" : "Right on \(street)"
        case .turnLeft, .rampLeft, .forkLeft:
            return street.isEmpty ? "Turn left" : "Left on \(street)"
        case .turnSlightRight:
            return street.isEmpty ? "Slight right" : "Slight right \(street)"
        case .turnSlightLeft:
            return street.isEmpty ? "Slight left" : "Slight left \(street)"
        case .turnSharpRight:
            return street.isEmpty ? "Sharp right" : "Sharp right \(street)"
        case .turnSharpLeft:
            return street.isEmpty ? "Sharp left" : "Sharp left \(street)"
        case .uturnLeft, .uturnRight:
            return "U-turn"
        case .roundaboutLeft, .roundaboutRight:
            return street.isEmpty ? "Roundabout" : "Roundabout to \(street)"
        case .arrive:
            return "Arrive"
        case .depart:
            return street.isEmpty ? "Head out" : "Head to \(street)"
        default:
            break
        }

        return street.isEmpty ? "Continue" : "Continue on \(street)"
    }

    private func abbreviatedStreet(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " Avenue", with: " Ave")
            .replacingOccurrences(of: " Street", with: " St")
            .replacingOccurrences(of: " Boulevard", with: " Blvd")
            .replacingOccurrences(of: " Road", with: " Rd")
            .replacingOccurrences(of: " Drive", with: " Dr")
            .replacingOccurrences(of: " Trail", with: " Trl")
    }

    private func condensedInstruction(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacements = [
            ("Turn right onto ", "Right on "),
            ("Turn left onto ", "Left on "),
            ("Turn right on ", "Right on "),
            ("Turn left on ", "Left on "),
            ("Continue onto ", "Continue on "),
            ("Head toward ", "Head to ")
        ]
        for (prefix, replacement) in replacements where text.lowercased().hasPrefix(prefix.lowercased()) {
            text = replacement + String(text.dropFirst(prefix.count))
            break
        }
        return abbreviatedStreet(text)
    }

    private func maneuverType(for maneuver: Maneuver) -> LiveNavState.ManeuverType {
        switch maneuver {
        case .turnRight, .rampRight, .forkRight: return .turnRight
        case .turnLeft, .rampLeft, .forkLeft: return .turnLeft
        case .turnSlightRight: return .slightRight
        case .turnSlightLeft: return .slightLeft
        case .turnSharpRight: return .sharpRight
        case .turnSharpLeft: return .sharpLeft
        case .uturnLeft, .uturnRight: return .uTurn
        case .arrive: return .arrive
        case .depart: return .depart
        case .roundaboutLeft, .roundaboutRight: return .roundabout
        default: return .straight
        }
    }

    private func maneuverType(from raw: String?) -> LiveNavState.ManeuverType? {
        guard let raw else { return nil }
        switch raw.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "turn_right", "right", "ramp_right", "fork_right": return .turnRight
        case "turn_left", "left", "ramp_left", "fork_left": return .turnLeft
        case "slight_right", "turn_slight_right": return .slightRight
        case "slight_left", "turn_slight_left": return .slightLeft
        case "sharp_right", "turn_sharp_right": return .sharpRight
        case "sharp_left", "turn_sharp_left": return .sharpLeft
        case "uturn", "u_turn", "uturn_left", "uturn_right": return .uTurn
        case "arrive", "arrival": return .arrive
        case "depart", "departure": return .depart
        case "roundabout", "roundabout_left", "roundabout_right": return .roundabout
        case "straight", "continue": return .straight
        default: return nil
        }
    }

    private func towardLabel(for step: RouteStep?) -> String {
        guard let step else { return "" }
        let street = step.streetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !street.isEmpty else { return "" }
        return "toward \(street)"
    }

    private func roadType(for step: RouteStep?) -> RoadType {
        guard let step else { return .street }
        let name = step.streetName.lowercased()
        if step.travelMode.lowercased().contains("walk") || step.travelMode.lowercased().contains("bike") {
            if name.contains("trail") || name.contains("path") || name.contains("beltline") || name.contains("greenway") {
                return .path
            }
        }
        if name.contains("i-") || name.contains("interstate") || name.contains("highway") || name.contains("hwy") {
            return .highway
        }
        if step.trafficRatio > 1.15 || name.contains("avenue") || name.contains("ave") || name.contains("boulevard") || name.contains("blvd") {
            return .arterial
        }
        return .street
    }

    private func roadType(from raw: String?) -> RoadType? {
        guard let raw else { return nil }
        switch raw.lowercased() {
        case "highway": return .highway
        case "arterial": return .arterial
        case "street": return .street
        case "path", "trail": return .path
        default: return nil
        }
    }

    private func resolvedHeading(appState: AppState, locationManager: LocationManager) -> Double {
        if let heading = locationManager.heading?.trueHeading, heading >= 0 {
            return heading
        }
        if let course = locationManager.userLocation?.course, course >= 0 {
            return course
        }
        return appState.cameraPosition.bearing
    }

    private func cardinalDirection(from heading: Double) -> String {
        let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let idx = Int((heading + 22.5) / 45) % dirs.count
        return dirs[max(0, idx)]
    }

    private func updateSpeedHistory(_ navState: LiveNavState) {
        var history = navState.speedHistoryMPH
        let last = history.last ?? -1
        if abs(last - navState.speedMPH) > 0.05 {
            history.append(navState.speedMPH)
            navState.speedHistoryMPH = Array(history.suffix(6))
        }

        switch navState.speedMPH {
        case ..<2.2: navState.paceClassification = "slow"
        case 2.2..<3.6: navState.paceClassification = "easy"
        case 3.6..<5.0: navState.paceClassification = "brisk"
        default: navState.paceClassification = "fast"
        }
    }

    private func updateElevation(
        navState: LiveNavState,
        route: Route?,
        progress: RouteProgress?,
        location: CLLocation?,
        currentStep: RouteStep?
    ) {
        let routeElevation = routeElevationFeet(route: route, progress: progress)
        let gpsElevation: Double? = {
            guard let location, location.verticalAccuracy >= 0, abs(location.altitude) > 1 else { return nil }
            return location.altitude * 3.28084
        }()

        navState.currentElevationFeet = gpsElevation ?? routeElevation ?? navState.currentElevationFeet

        if let routeGrade = routeGradePercent(route: route, progress: progress) {
            navState.currentGradePercent = routeGrade
        } else if let currentStep, currentStep.distanceMeters > 0 {
            let distanceFeet = Double(currentStep.distanceMeters) * 3.28084
            navState.currentGradePercent = (Double(currentStep.elevationGainFt) / max(distanceFeet, 1)) * 100
        }

        if let progress {
            navState.elevationTrendFeet = Double(progress.elevationProfile.reduce(0, +))
            navState.netElevationChangeFt = navState.elevationTrendFeet
            navState.elevationProfileAhead = normalizedElevationProfile(progress.elevationProfile)
        } else {
            navState.elevationTrendFeet = Double(route?.elevationGainFt ?? 0)
            navState.netElevationChangeFt = navState.elevationTrendFeet
            navState.elevationProfileAhead = routeElevationAhead(route: route, progress: progress)
        }

        navState.gradeSeverityLabel = gradeSeverity(for: navState.currentGradePercent)
    }

    private func routeElevationFeet(route: Route?, progress: RouteProgress?) -> Double? {
        guard let route, !route.elevationProfile.isEmpty else { return nil }
        let fraction = progressFraction(route: route, progress: progress)
        let index = min(max(Int(Double(route.elevationProfile.count - 1) * fraction), 0), route.elevationProfile.count - 1)
        return route.elevationProfile[index].elevationMeters * 3.28084
    }

    private func routeGradePercent(route: Route?, progress: RouteProgress?) -> Double? {
        guard let route, !route.elevationProfile.isEmpty else { return nil }
        let fraction = progressFraction(route: route, progress: progress)
        let index = min(max(Int(Double(route.elevationProfile.count - 1) * fraction), 0), route.elevationProfile.count - 1)
        return route.elevationProfile[index].grade
    }

    private func progressFraction(route: Route, progress: RouteProgress?) -> Double {
        guard let progress else { return 0 }
        let totalMeters = max(route.distanceMiles * Units.metersPerMile, 1)
        let completedMeters = max(0, totalMeters - progress.totalDistanceRemaining)
        return min(1, max(0, completedMeters / totalMeters))
    }

    private func normalizedElevationProfile(_ profile: [Int]) -> [Double] {
        let values = Array(profile.prefix(8)).map(Double.init)
        guard !values.isEmpty else { return [] }
        let maxAbs = max(values.map { abs($0) }.max() ?? 1, 1)
        return values.map { min(1, max(-1, $0 / maxAbs)) }
    }

    private func routeElevationAhead(route: Route?, progress: RouteProgress?) -> [Double] {
        guard let route, route.elevationProfile.count > 1 else { return [] }
        let start = min(max(Int(Double(route.elevationProfile.count - 1) * progressFraction(route: route, progress: progress)), 0), route.elevationProfile.count - 1)
        let samples = route.elevationProfile.suffix(from: start).prefix(8)
        return samples.map { min(1, max(-1, $0.grade / 10.0)) }
    }

    private func gradeSeverity(for grade: Double) -> String {
        switch abs(grade) {
        case ..<1: return "flat"
        case 1..<3: return "gentle"
        case 3..<6: return "moderate"
        case 6..<10: return "steep"
        default: return "extreme"
        }
    }

    private func updateShade(
        navState: LiveNavState,
        route: Route?,
        progress: RouteProgress?,
        steps: [RouteStep],
        currentIndex: Int,
        navShadeSegments: [ShadeSegment],
        telemetryAvailable: Bool
    ) {
        guard FeatureGate.isEnabled(.shadeRouting),
              route?.shouldShowShadeFeatures == true else {
            clearShadeFeatures(navState: navState, routeID: route?.id)
            return
        }

        if !routeSegments.isEmpty, lastShadeResponse != nil {
            updateNavStateShadeProperties(navState: navState)
            return
        }

        let routeShade = route?.shadeScore ?? 0
        let stepShadeSegments = shadeSegmentsAhead(steps: steps, currentIndex: currentIndex, navShadeSegments: navShadeSegments)
        let backendShadeSegments = Array((route?.shadeSegments ?? []).prefix(8)).map(\.shadePercent)
        let displayShadeSegments = stepShadeSegments.isEmpty ? backendShadeSegments : stepShadeSegments
        let hasShadeData = telemetryAvailable || !displayShadeSegments.isEmpty || routeHasShadeData(route)
        guard hasShadeData else {
            markShadeUnavailable(navState: navState)
            return
        }

        navState.shadeFeaturesAvailable = true
        let remainingShade = telemetryAvailable
            ? ((progress?.shadePercentageRemaining ?? routeShade / 100) * 100)
            : routeShade
        navState.shadePercentRemaining = min(100, max(0, remainingShade))
        navState.shadeSegments = displayShadeSegments
        navState.shadeQualityLabel = shadeLabel(for: navState.shadeSegments.isEmpty ? navState.shadePercentRemaining : average(navState.shadeSegments))
        navState.nextShadedSegmentDistanceMiles = nextShadedSegmentDistanceMiles(steps: steps, from: currentIndex)
        navState.nextShadeTransitionFt = nextShadeTransitionFeet(steps: steps, from: currentIndex, currentShadePercent: navState.shadeSegments.first ?? navState.shadePercentRemaining)
        navState.shadePrimarySource = primaryShadeSource(navShadeSegments.first?.shadeSource)
        navState.shadeDataConfidence = max(navState.shadeDataConfidence, route?.shadeConfidence ?? 0.5)
    }

    private func configureShadeRouteIfNeeded(route: Route?, currentIndex: Int, navState: LiveNavState) {
        guard FeatureGate.isEnabled(.shadeRouting) else {
            clearShadeFeatures(navState: navState, routeID: route?.id)
            return
        }
        guard let route else {
            clearShadeFeatures(navState: navState, routeID: nil)
            return
        }
        guard route.shouldShowShadeFeatures else {
            clearShadeFeatures(navState: navState, routeID: route.id)
            return
        }
        if activeShadeRouteID == route.id, !routeSegments.isEmpty {
            return
        }

        stopShadeRefresh()
        activeShadeRouteID = route.id
        routeSegments = RouteSegment.derived(from: route)
        let hasInitialShadeData = routeHasShadeData(route)
        if !hasInitialShadeData {
            for index in routeSegments.indices {
                routeSegments[index].shadePercent = 0
                routeSegments[index].shadeSource = .none
                routeSegments[index].shadeConfidence = 0
                routeSegments[index].buildingShadePct = 0
                routeSegments[index].canopyShadePct = 0
            }
            markShadeUnavailable(navState: navState)
        } else {
            navState.shadeFeaturesAvailable = true
        }
        currentSegmentIndex = routeSegments.isEmpty
            ? 0
            : min(max(currentIndex, 0), routeSegments.count - 1)

        let coordinates = ShadeAPIClient.sampledCoordinates(route.polylineCoords, maxPoints: 80)
        guard coordinates.count >= 2 else { return }
        startShadeRefresh(
            coordinates: coordinates,
            navState: navState,
            fetchImmediately: !hasInitialShadeData
        )
        if hasInitialShadeData {
            updateNavStateShadeProperties(navState: navState)
            NotificationCenter.default.post(name: .shadeDataRefreshed, object: routeSegments)
        }
    }

    private func routeHasShadeData(_ route: Route?) -> Bool {
        guard FeatureGate.isEnabled(.shadeRouting),
              let route,
              route.shouldShowShadeFeatures else { return false }
        return route.shadeSummary?.hasData == true
            || !route.shadeSegments.isEmpty
            || route.shadeScore > 0
    }

    private func clearShadeFeatures(navState: LiveNavState, routeID: UUID?) {
        if activeShadeRouteID == routeID,
           routeSegments.isEmpty,
           !navState.shadeFeaturesAvailable {
            return
        }
        stopShadeRefresh()
        activeShadeRouteID = routeID
        routeSegments.removeAll()
        currentSegmentIndex = 0
        lastShadeResponse = nil
        navState.shadeFeaturesAvailable = false
        navState.shadePercentRemaining = 0
        navState.shadeSegments = []
        navState.shadeQualityLabel = "Unavailable"
        navState.nextShadedSegmentDistanceMiles = 0
        navState.nextShadeTransitionFt = 0
        navState.shadePrimarySource = .none
        navState.shadeDataConfidence = 0
        navState.currentSegmentBuildingShadePct = 0
        navState.currentSegmentCanopyShadePct = 0
        navState.shadeAheadBuildingPct = 0
        navState.shadeAheadCanopyPct = 0
        NotificationCenter.default.post(name: .shadeDataRefreshed, object: [RouteSegment]())
    }

    private func markShadeUnavailable(navState: LiveNavState) {
        navState.shadeFeaturesAvailable = false
        navState.shadePercentRemaining = 0
        navState.shadeSegments = []
        navState.shadeQualityLabel = "Unavailable"
        navState.nextShadedSegmentDistanceMiles = 0
        navState.nextShadeTransitionFt = 0
        navState.shadePrimarySource = .none
        navState.shadeDataConfidence = 0
        navState.currentSegmentBuildingShadePct = 0
        navState.currentSegmentCanopyShadePct = 0
        navState.shadeAheadBuildingPct = 0
        navState.shadeAheadCanopyPct = 0
    }

    private func startShadeRefresh(
        coordinates: [CLLocationCoordinate2D],
        navState: LiveNavState,
        fetchImmediately: Bool
    ) {
        if fetchImmediately {
            Task { await fetchAndApplyShade(coordinates: coordinates, navState: navState) }
        }
        shadeRefreshTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self, weak navState] _ in
            Task { @MainActor [weak self, weak navState] in
                guard let self, let navState else { return }
                await self.fetchAndApplyShade(coordinates: coordinates, navState: navState)
            }
        }
    }

    private func stopShadeRefresh() {
        shadeRefreshTimer?.invalidate()
        shadeRefreshTimer = nil
    }

    private func fetchAndApplyShade(
        coordinates: [CLLocationCoordinate2D],
        navState: LiveNavState
    ) async {
        do {
            let response = try await shadeAPIClient.fetchRouteShade(coordinates: coordinates)
            lastShadeResponse = response
            applyShadeResponse(response, navState: navState)
        } catch ShadeAPIError.serverError(let code) {
            print("[ShadeAPI] Server error \(code); keeping existing shade values")
            if lastShadeResponse == nil, !routeSegmentsContainShadeData {
                markShadeUnavailable(navState: navState)
            }
        } catch {
            print("[ShadeAPI] Fetch failed: \(error)")
            if lastShadeResponse == nil, !routeSegmentsContainShadeData {
                markShadeUnavailable(navState: navState)
            }
        }
    }

    private var routeSegmentsContainShadeData: Bool {
        routeSegments.contains {
            $0.shadeConfidence > 0 || $0.shadeSource.normalized != .none
        }
    }

    private func applyShadeResponse(_ response: ShadeRouteResponse, navState: LiveNavState) {
        guard !response.segments.isEmpty else {
            markShadeUnavailable(navState: navState)
            NotificationCenter.default.post(name: .shadeDataRefreshed, object: routeSegments)
            return
        }

        for shadeSegment in response.segments {
            let idx = shadeSegment.index
            guard idx >= 0, idx < routeSegments.count else { continue }
            routeSegments[idx].shadePercent = min(100, max(0, shadeSegment.shadePercent))
            routeSegments[idx].shadeSource = shadeSegment.shadeSource.normalized
            routeSegments[idx].shadeConfidence = min(1, max(0, shadeSegment.confidence))
            routeSegments[idx].buildingShadePct = min(100, max(0, shadeSegment.buildingShadePct))
            routeSegments[idx].canopyShadePct = min(100, max(0, shadeSegment.canopyShadePct))
            routeSegments[idx].shadowPolygonGeoJSON = shadeSegment.shadowPolygonGeoJSON
        }

        updateNavStateShadeProperties(navState: navState)
        NotificationCenter.default.post(name: .shadeDataRefreshed, object: routeSegments)
    }

    private func updateNavStateShadeProperties(navState: LiveNavState) {
        guard !routeSegments.isEmpty else { return }
        let safeIndex = min(max(currentSegmentIndex, 0), routeSegments.count - 1)
        let remaining = Array(routeSegments.suffix(from: safeIndex))
        let hasData = remaining.contains { segment in
            segment.shadeConfidence > 0 || segment.shadeSource.normalized != .none
        }
        guard hasData else {
            markShadeUnavailable(navState: navState)
            return
        }
        navState.shadeFeaturesAvailable = true

        let totalDist = remaining.map(\.distanceMiles).reduce(0, +)
        if totalDist > 0 {
            let weightedShade = remaining.map { $0.shadePercent * $0.distanceMiles }.reduce(0, +)
            navState.shadePercentRemaining = weightedShade / totalDist
            let weightedCanopy = remaining.map { $0.canopyShadePct * $0.distanceMiles }.reduce(0, +)
            let weightedBuilding = remaining.map { $0.buildingShadePct * $0.distanceMiles }.reduce(0, +)
            navState.shadeAheadCanopyPct = weightedCanopy / totalDist
            navState.shadeAheadBuildingPct = weightedBuilding / totalDist
        } else {
            navState.shadePercentRemaining = remaining.first?.shadePercent ?? 0
            navState.shadeAheadCanopyPct = remaining.first?.canopyShadePct ?? 0
            navState.shadeAheadBuildingPct = remaining.first?.buildingShadePct ?? 0
        }

        navState.shadeSegments = Array(remaining.prefix(8)).map(\.shadePercent)
        navState.shadeQualityLabel = shadeLabel(for: navState.shadePercentRemaining)
        navState.nextShadedSegmentDistanceMiles = nextShadedSegmentDistanceMiles(remaining: remaining)
        updateNextShadeTransition(navState: navState, remaining: remaining)

        let sources = remaining.map { $0.shadeSource.normalized }
        let sourceCounts = Dictionary(grouping: sources, by: { $0 }).mapValues(\.count)
        navState.shadePrimarySource = sourceCounts.max(by: { $0.value < $1.value })?.key ?? .none
        navState.shadeDataConfidence = remaining.isEmpty
            ? 1.0
            : remaining.map(\.shadeConfidence).reduce(0, +) / Double(remaining.count)
        navState.solarElevationDegrees = lastShadeResponse?.solarElevationDeg ?? navState.solarElevationDegrees

        let current = routeSegments[safeIndex]
        navState.currentSegmentBuildingShadePct = current.buildingShadePct
        navState.currentSegmentCanopyShadePct = current.canopyShadePct
    }

    private func nextShadedSegmentDistanceMiles(remaining: [RouteSegment]) -> Double {
        var distance = 0.0
        for segment in remaining {
            if segment.shadePercent >= 50 { break }
            distance += segment.distanceMiles
        }
        return distance
    }

    private func updateNextShadeTransition(navState: LiveNavState, remaining: [RouteSegment]) {
        guard remaining.count > 1 else {
            navState.nextShadeTransitionFt = 0
            return
        }

        var distanceAccumulated = 0.0
        for idx in 0..<(remaining.count - 1) {
            let delta = abs(remaining[idx + 1].shadePercent - remaining[idx].shadePercent)
            distanceAccumulated += remaining[idx].distanceMiles * 5280
            if delta > 40 {
                navState.nextShadeTransitionFt = distanceAccumulated
                return
            }
        }
        navState.nextShadeTransitionFt = 0
    }

    func advanceSegmentIfNeeded(userLocation: CLLocationCoordinate2D, navState: LiveNavState) {
        guard currentSegmentIndex < routeSegments.count - 1 else { return }
        guard let nextStart = routeSegments[currentSegmentIndex + 1].coordinates.first else { return }
        if userLocation.distance(to: nextStart) < 15 {
            currentSegmentIndex += 1
            updateNavStateShadeProperties(navState: navState)
        }
    }

    private func shadeSegmentsAhead(steps: [RouteStep], currentIndex: Int, navShadeSegments: [ShadeSegment]) -> [Double] {
        if !navShadeSegments.isEmpty {
            return Array(navShadeSegments.prefix(8)).map { min(100, max(0, $0.shadeLevel * 100)) }
        }
        let start = min(max(currentIndex, 0), max(steps.count - 1, 0))
        let values = steps.isEmpty ? [] : steps.suffix(from: start).prefix(8).compactMap { step -> Double? in
            guard let shade = step.segmentScores["shade"] ?? step.segmentScores["shade_percent"] else { return nil }
            let raw = shade > 1 ? shade : shade * 100
            return min(100, max(0, raw))
        }
        return Array(values)
    }

    private func shadeLabel(for pct: Double) -> String {
        switch pct {
        case 75...: return "Excellent"
        case 50..<75: return "Good"
        case 25..<50: return "Fair"
        default: return "Low"
        }
    }

    private func nextShadedSegmentDistanceMiles(steps: [RouteStep], from index: Int) -> Double {
        guard !steps.isEmpty else { return 0 }
        var distanceMeters = 0.0
        var sawShadeData = false
        for step in steps.suffix(from: min(max(index, 0), steps.count - 1)) {
            guard let raw = step.segmentScores["shade"] ?? step.segmentScores["shade_percent"] else { continue }
            sawShadeData = true
            let shadeScore = raw > 1 ? raw / 100 : raw
            if shadeScore >= 0.5 { break }
            distanceMeters += Double(step.distanceMeters)
        }
        return sawShadeData ? distanceMeters / Units.metersPerMile : 0
    }

    private func nextShadeTransitionFeet(steps: [RouteStep], from index: Int, currentShadePercent: Double) -> Double {
        guard !steps.isEmpty else { return 0 }
        let shadedNow = currentShadePercent >= 50
        var distanceMeters = 0.0
        var sawShadeData = false
        for step in steps.suffix(from: min(max(index, 0), steps.count - 1)) {
            guard let raw = step.segmentScores["shade"] ?? step.segmentScores["shade_percent"] else { continue }
            sawShadeData = true
            let shadePercent = raw > 1 ? raw : raw * 100
            if (shadePercent >= 50) != shadedNow { break }
            distanceMeters += Double(step.distanceMeters)
        }
        return sawShadeData ? distanceMeters * 3.28084 : 0
    }

    private func primaryShadeSource(_ source: ShadeSource?) -> ShadeSource {
        source?.normalized ?? .none
    }

    private func refreshWeatherIfNeeded(navState: LiveNavState, location: CLLocation?) {
        guard let location else { return }

        let movedFar = lastWeatherFetchLocation.map { location.distance(from: $0) > 300 } ?? true
        let stale = Date().timeIntervalSince(lastWeatherFetchAt) > 10 * 60
        guard movedFar || stale else { return }

        lastWeatherFetchLocation = location
        lastWeatherFetchAt = Date()
        Task { await liveWeatherManager.fetchWeather(for: location, navState: navState) }
        startWeatherRefresh(navState: navState)
    }

    private func startWeatherRefresh(navState: LiveNavState) {
        guard weatherRefreshTimer == nil else { return }
        weatherRefreshTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self, weak navState] _ in
            Task { @MainActor [weak self, weak navState] in
                guard let self, let navState,
                      let location = self.cachedLocationManager?.userLocation ?? self.lastKnownLocation else { return }
                self.lastWeatherFetchLocation = location
                self.lastWeatherFetchAt = Date()
                await self.liveWeatherManager.fetchWeather(for: location, navState: navState)
            }
        }
        BackgroundSessionManager.scheduleWeatherRefresh()
    }

    private func feelsLikeTemperature(_ tempF: Double, uvIndex: Double, humidity: Int) -> Double {
        let sunLoad = max(0, uvIndex - 3) * 0.55
        let humidityLoad = max(0, Double(humidity) - 55) * 0.04
        return tempF + sunLoad + humidityLoad
    }

    private func weatherLabel(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "Clear" : "Clear night"
        case 1, 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67, 80...82: return "Rain"
        case 71...77: return "Snow"
        case 95...99: return "Storm"
        default: return "Live"
        }
    }

    private func walkingComfortScore(tempF: Double, feelsF: Double, uv: Int, humidity: Int, wind: Double) -> Int {
        var score = 10
        score -= max(0, Int((feelsF - 78) / 5))
        score -= max(0, uv - 5) / 2
        score -= max(0, humidity - 65) / 15
        score -= wind > 18 ? 1 : 0
        return max(1, min(10, score))
    }

    private func isPeakHeatWindow() -> Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return (13...16).contains(hour)
    }

    private func updateCalories(navState: LiveNavState, appState: AppState) {
        if sessionStartDate == nil { sessionStartDate = Date() }
        let met: Double
        let shouldTrackCalories: Bool
        switch appState.travelMode {
        case .walking:
            met = 3.5
            shouldTrackCalories = true
            navState.plannedPaceMPH = 3.0
        case .bicycling:
            switch appState.bikeAssistMode {
            case .pedal:
                met = 6.8
                shouldTrackCalories = true
                navState.plannedPaceMPH = 10.0
            case .electric:
                met = 0.0
                shouldTrackCalories = false
                navState.plannedPaceMPH = 14.0
            case .scooter:
                met = 0.0
                shouldTrackCalories = false
                navState.plannedPaceMPH = 13.0
            }
        case .transit:
            met = 0.0
            shouldTrackCalories = false
            navState.plannedPaceMPH = 3.0
        }
        navState.metValue = met

        guard let sessionStartDate else { return }
        let hours = max(0, Date().timeIntervalSince(sessionStartDate) / 3600)
        guard shouldTrackCalories else {
            navState.caloriesBurned = 0
            navState.projectedTotalCalories = 0
            navState.calorieBurnRatePerMin = 0
            navState.activeMinutes = Int((hours * 60).rounded(.down))
            return
        }
        let effectiveWeightKg = navState.bodyWeightKg > 0
            ? navState.bodyWeightKg
            : (navState.healthKitBodyMassKg > 0 ? navState.healthKitBodyMassKg : 75)
        let fallbackRate = (met * effectiveWeightKg * (1 + max(0, navState.currentGradePercent) * 0.035)) / 60.0
        let liveRate = navState.heartRateBPM > 0 && navState.calorieBurnRatePerMin > 0
            ? navState.calorieBurnRatePerMin
            : fallbackRate
        let estimatedBurned = Int((liveRate * hours * 60).rounded())
        let burned = navState.healthKitSessionActiveEnergyCalories > 0
            ? navState.healthKitSessionActiveEnergyCalories
            : estimatedBurned
        navState.caloriesBurned = burned
        navState.activeMinutes = max(
            navState.healthKitSessionExerciseMinutes,
            Int((hours * 60).rounded(.down))
        )

        let completedMiles = max(0.01, navState.speedMPH * hours)
        let totalMiles = completedMiles + max(0, navState.remainingDistanceMiles)
        let projected = totalMiles / completedMiles
        navState.projectedTotalCalories = max(burned, Int((Double(max(burned, 1)) * projected).rounded()))
        navState.calorieBurnRatePerMin = liveRate
        navState.heatSlowdownActive = navState.feelsLikeFahrenheit >= 90
        navState.effortLevel = effortLevel(tempF: navState.feelsLikeFahrenheit, grade: navState.currentGradePercent)
    }

    private func effortLevel(tempF: Double, grade: Double) -> LiveNavState.EffortLevel {
        let load = max(0, tempF - 80) / 8 + max(0, grade) / 3
        switch load {
        case ..<1.2: return .easy
        case 1.2..<2.4: return .moderate
        case 2.4..<3.8: return .hard
        default: return .grueling
        }
    }

    private func updateRouteIntelligence(
        navState: LiveNavState,
        route: Route?,
        progress: RouteProgress?,
        steps: [RouteStep],
        currentIndex: Int,
        mode: TravelMode
    ) {
        let routeComfort = Int(((progress?.comfortScore ?? (route?.comfortScore.total ?? 70) / 100) * 100).rounded())
        if navState.comfortScore == 0 { navState.comfortScore = max(0, min(100, routeComfort)) }
        let shadeScore = navState.shadeFeaturesAvailable
            ? Int(navState.shadePercentRemaining.rounded())
            : 50
        let heatScore = max(0, min(100, 100 - Int(max(0, navState.feelsLikeFahrenheit - 72) * 2.2)))
        let uvScore = max(0, 100 - navState.uvIndex * 10)
        let aqiScore = navState.aqiValue > 0 ? max(0, 100 - max(0, navState.aqiValue - 40)) : 75
        let windScore = max(0, 100 - Int(navState.windSpeedMPH * 3))
        navState.comfortBreakdown = .init(
            shadeScore: shadeScore,
            heatScore: heatScore,
            uvScore: uvScore,
            aqiScore: aqiScore,
            windScore: windScore,
            dominantFactor: dominantFactor(scores: navState.shadeFeaturesAvailable
                ? ["shade": shadeScore, "heat": heatScore, "UV": uvScore, "air quality": aqiScore, "wind": windScore]
                : ["heat": heatScore, "UV": uvScore, "air quality": aqiScore, "wind": windScore]),
            verdict: comfortVerdict(navState.comfortScore)
        )

        if let route {
            navState.canopyPercent = route.greenScore
            navState.canopyQualityLabel = canopyLabel(for: route.greenScore)
            navState.canopySegmentsAhead = routeCanopySegments(steps: steps, currentIndex: currentIndex, fallback: route.greenScore)

            if route.safetyDataAvailable && navState.safetyScore == 0 {
                navState.safetyScore = Int(route.safetyScore.rounded())
                navState.safetyVerdict = safetyVerdict(for: navState.safetyScore)
                navState.lightingQuality = route.safetyScore >= 75 ? "well-lit" : route.safetyScore >= 50 ? "partial" : "dim"
                navState.footTrafficLevel = route.safetyScore >= 75 ? "busy" : route.safetyScore >= 50 ? "moderate" : "sparse"
                navState.hasSidewalk = true
            }
        }

        updateTransitFallback(navState: navState, steps: steps, currentIndex: currentIndex, mode: mode)
        updateNighttime(navState)
    }

    private func dominantFactor(scores: [String: Int]) -> String {
        scores.min { $0.value < $1.value }?.key ?? ""
    }

    private func comfortVerdict(_ score: Int) -> String {
        switch score {
        case 75...: return "excellent"
        case 55..<75: return "good"
        case 35..<55: return "moderate"
        case 20..<35: return "poor"
        default: return "dangerous"
        }
    }

    private func canopyLabel(for percent: Double) -> String {
        switch percent {
        case 70...: return "lush"
        case 40..<70: return "moderate"
        case 15..<40: return "sparse"
        default: return "exposed"
        }
    }

    private func routeCanopySegments(steps: [RouteStep], currentIndex: Int, fallback: Double) -> [Double] {
        guard !steps.isEmpty else { return Array(repeating: fallback, count: 8) }
        let start = min(max(currentIndex, 0), steps.count - 1)
        return Array(steps.suffix(from: start).prefix(8)).map { step in
            min(100, max(0, step.segmentScores["green"].map { $0 > 1 ? $0 : $0 * 100 } ?? fallback))
        }
    }

    private func safetyVerdict(for score: Int) -> String {
        switch score {
        case 70...: return "safe"
        case 40..<70: return "use caution"
        default: return "avoid if possible"
        }
    }

    private func updateTransitFallback(navState: LiveNavState, steps: [RouteStep], currentIndex: Int, mode: TravelMode) {
        guard mode == .transit else { return }
        let start = min(max(currentIndex, 0), max(steps.count - 1, 0))
        guard let transitStep = steps.suffix(from: start).first(where: { $0.transitLineName != nil }) else { return }
        navState.nextTransitRoute = transitStep.transitLineName ?? "Transit"
        navState.nearestStopName = transitStep.transitDepartureStop ?? transitStep.streetName
        navState.nearestStopDistanceFt = max(0, Double(transitStep.distanceMeters) * 3.28084)
        navState.walkTimeToStopMin = max(1, Double(transitStep.distanceMeters) / max(navState.speedMPH * 26.8224, 60))
        navState.nextTransitArrivalMin = navState.nextTransitArrivalMin > 0 ? navState.nextTransitArrivalMin : max(2, Int(navState.walkTimeToStopMin.rounded(.up)) + 2)
        navState.canMakeTransit = navState.walkTimeToStopMin < Double(navState.nextTransitArrivalMin) - 0.5
    }

    private func updateNighttime(_ navState: LiveNavState) {
        let hour = Calendar.current.component(.hour, from: Date())
        navState.isNighttime = hour >= 20 || hour < 6
    }

    private func applyBackendPayload(navState: LiveNavState, payload: NavUpdatePayload?) {
        guard let payload else { return }

        if let step = payload.dict("step") {
            navState.nextStepManeuverType = maneuverType(from: dictString(step, "maneuver")) ?? navState.nextStepManeuverType
            if let instruction = dictString(step, "instruction"), !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                navState.nextStepInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let toward = dictString(step, "toward"), !toward.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                navState.nextStepTowardLabel = abbreviatedStreet(toward)
            }
            if let distance = dictDouble(step, "distance_miles"), navState.nextStepDistanceMiles <= 0 {
                navState.nextStepDistanceMiles = distance
            }
            navState.nextStepRoadType = roadType(from: dictString(step, "road_type")) ?? navState.nextStepRoadType
            navState.laneGuidance = dictDict(step, "lane_guidance").flatMap(laneGuidance(from:))

            if let afterNext = dictDict(step, "after_next") {
                if let instruction = dictString(afterNext, "instruction"), !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    navState.afterNextStepInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let distance = dictDouble(afterNext, "distance_miles"), navState.afterNextStepDistanceMiles <= 0 {
                    navState.afterNextStepDistanceMiles = distance
                }
            }
        }

        if let score = payload.int("comfort_score") { navState.comfortScore = max(0, min(100, score)) }
        if let breakdown = payload.dict("comfort_breakdown") {
            navState.comfortBreakdown = .init(
                shadeScore: dictInt(breakdown, "shade") ?? navState.comfortBreakdown.shadeScore,
                heatScore: dictInt(breakdown, "heat") ?? navState.comfortBreakdown.heatScore,
                uvScore: dictInt(breakdown, "uv") ?? navState.comfortBreakdown.uvScore,
                aqiScore: dictInt(breakdown, "aqi") ?? navState.comfortBreakdown.aqiScore,
                windScore: dictInt(breakdown, "wind") ?? navState.comfortBreakdown.windScore,
                dominantFactor: dictString(breakdown, "dominant_factor") ?? navState.comfortBreakdown.dominantFactor,
                verdict: dictString(breakdown, "verdict") ?? navState.comfortBreakdown.verdict
            )
        }
        if navState.shadeFeaturesAvailable {
            if let values = payload.doubleArray("shade_segments"), !values.isEmpty { navState.shadeSegments = values }
            if let source = payload.string("shade_primary_source") { navState.shadePrimarySource = shadeSource(from: source) }
        }
        if let values = payload.doubleArray("elevation_profile_ahead"), !values.isEmpty, navState.elevationProfileAhead.isEmpty {
            navState.elevationProfileAhead = values
        }
        if let value = payload.double("net_elevation_change_ft"), navState.netElevationChangeFt == 0 {
            navState.netElevationChangeFt = value
        }

        if let aqi = payload.dict("aqi") {
            if let value = dictInt(aqi, "value") {
                navState.aqiValue = value
                navState.aqiCategory = aqiCategory(from: dictString(aqi, "category"), fallbackValue: value)
            }
            navState.pm25 = dictDouble(aqi, "pm25") ?? navState.pm25
            navState.ozoneValue = dictInt(aqi, "ozone") ?? navState.ozoneValue
            navState.pollenLevel = pollenLevel(from: dictString(aqi, "pollen")) ?? navState.pollenLevel
        }

        if let canopy = payload.double("canopy_percent") { navState.canopyPercent = canopy; navState.canopyQualityLabel = canopyLabel(for: canopy) }
        if let values = payload.doubleArray("canopy_segments"), !values.isEmpty { navState.canopySegmentsAhead = values }

        if let transit = payload.dict("transit") {
            navState.nearestStopName = dictString(transit, "stop_name") ?? navState.nearestStopName
            navState.nearestStopDistanceFt = dictDouble(transit, "stop_distance_ft") ?? navState.nearestStopDistanceFt
            navState.nextTransitArrivalMin = dictInt(transit, "next_arrival_min") ?? navState.nextTransitArrivalMin
            navState.nextTransitRoute = dictString(transit, "route") ?? navState.nextTransitRoute
            navState.walkTimeToStopMin = dictDouble(transit, "walk_time_min") ?? navState.walkTimeToStopMin
            navState.transitAfterNextMin = dictInt(transit, "after_next_min") ?? navState.transitAfterNextMin
            navState.transitAgency = dictString(transit, "agency") ?? navState.transitAgency
            navState.canMakeTransit = navState.walkTimeToStopMin < Double(navState.nextTransitArrivalMin) - 0.5
        }

        if let solar = payload.dict("solar"), lastKnownLocation == nil {
            navState.solarElevationDegrees = dictDouble(solar, "elevation_deg") ?? navState.solarElevationDegrees
            navState.solarAzimuthDegrees = dictDouble(solar, "azimuth_deg") ?? navState.solarAzimuthDegrees
            navState.sunsetTimeLabel = dictString(solar, "sunset_label") ?? navState.sunsetTimeLabel
            navState.shadowLengthLabel = dictString(solar, "shadow_length") ?? navState.shadowLengthLabel
            navState.sunRelativeToHeading = sunRelative(from: dictString(solar, "sun_relative")) ?? navState.sunRelativeToHeading
        }

        if let safety = payload.dict("safety") {
            navState.safetyScore = dictInt(safety, "score") ?? navState.safetyScore
            navState.lightingQuality = dictString(safety, "lighting") ?? navState.lightingQuality
            navState.footTrafficLevel = dictString(safety, "foot_traffic") ?? navState.footTrafficLevel
            navState.hasSidewalk = dictBool(safety, "has_sidewalk") ?? navState.hasSidewalk
            navState.safetyVerdict = dictString(safety, "verdict") ?? navState.safetyVerdict
            navState.safetyAlertMessage = dictString(safety, "alert") ?? navState.safetyAlertMessage
        }

    }

    private func updateWeatherDerivedFlags(_ navState: LiveNavState) {
        if navState.weatherComfortScore > 0 {
            navState.walkingComfortScore = max(1, min(10, Int((Double(navState.weatherComfortScore) / 10.0).rounded())))
        }
        navState.peakHeatWindowActive = navState.feelsLikeFahrenheit >= 88 && isPeakHeatWindow()
        if navState.peakHeatWindowActive && navState.peakHeatWindowLabel.isEmpty {
            navState.peakHeatWindowLabel = "peak 2-4 PM"
        }
    }

    private func updateCompletedDistance(navState: LiveNavState, route: Route?, progress: RouteProgress?) {
        guard let route else { return }
        let totalMiles = max(0, route.distanceMiles)
        let remainingMiles = max(0, (progress?.totalDistanceRemaining ?? totalMiles * Units.metersPerMile) / Units.metersPerMile)
        navState.completedDistanceMiles = min(totalMiles, max(0, totalMiles - remainingMiles))
    }

    private func updateWorkoutRouteIfNeeded(location: CLLocation?) {
        guard let location else { return }
        let movedEnough = lastWorkoutRouteLocation.map { location.distance(from: $0) >= 5 } ?? true
        guard movedEnough else { return }

        workoutManager.addRouteLocation(location)
        lastWorkoutRouteLocation = location
    }

    private func syncLiveActivity(navState: LiveNavState, appState: AppState) {
        if !liveActivityManager.isActive {
            liveActivityManager.startActivity(
                origin: navState.originName,
                destination: navState.destinationName,
                transportMode: appState.travelMode.rawValue,
                navState: navState,
                route: appState.selectedRoute,
                authToken: appState.sessionToken
            )
        } else {
            liveActivityManager.update(navState: navState)
        }
    }

    private func startBackgroundWeatherObserver(navState: LiveNavState) {
        guard backgroundWeatherObserver == nil else { return }
        backgroundWeatherObserver = NotificationCenter.default.addObserver(
            forName: .backgroundWeatherRefresh,
            object: nil,
            queue: .main
        ) { [weak self, weak navState] _ in
            Task { @MainActor [weak self, weak navState] in
                guard let self, let navState,
                      let location = self.cachedLocationManager?.userLocation ?? self.lastKnownLocation else { return }
                self.lastWeatherFetchLocation = location
                self.lastWeatherFetchAt = Date()
                await self.liveWeatherManager.fetchWeather(for: location, navState: navState)
            }
        }
    }

    private func startHealthAuthorizationObserver(navState: LiveNavState) {
        guard healthAuthorizationObserver == nil else { return }
        healthAuthorizationObserver = NotificationCenter.default.addObserver(
            forName: .brightMapsHealthAuthorizationChanged,
            object: nil,
            queue: .main
        ) { [weak self, weak navState] notification in
            let authorized = (notification.object as? Bool)
                ?? BrightMapsHealthStore.shared.authorizationGranted
            Task { @MainActor [weak self, weak navState] in
                guard let self, let navState else { return }
                navState.healthKitAuthorized = authorized
                navState.healthKitStatusLabel = authorized ? "Health connected" : "Health access needed"
                guard authorized else { return }
                self.healthKitManager.startSession(navState: navState)
                self.healthKitService.stopLiveUpdates()
                self.healthKitService.startLiveUpdates(navState: navState, sessionStartDate: self.sessionStartDate ?? Date())
            }
        }
    }

    private func transitRemainingSecondsIfAvailable(route: Route?, mode: TravelMode) -> TimeInterval? {
        guard mode == .transit,
              let arrivalDate = route?.transitPlannedArrivalDate
        else { return nil }
        return max(0, arrivalDate.timeIntervalSinceNow)
    }

    private func startHydrationTracking() {
        hydrationTimer?.invalidate()
        hydrationTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateHydration() }
        }
    }

    private func updateHydration() {
        guard let navState else { return }
        let tempF = navState.temperatureFahrenheit
        let humidity = Double(navState.humidity)
        let metValue = navState.metValue

        let baseRate = 0.5
        let heatMod = max(0, (tempF - 75) / 10) * 0.3
        let exertionMod = (metValue / 3.5) * 0.4
        let humidityMod = max(0, (humidity - 60) / 40) * 0.2
        let sweatRateOzHr = baseRate + heatMod + exertionMod + humidityMod

        let elapsedSinceDrink = Date().timeIntervalSince(lastDrinkDate) / 3600
        let sweatSinceDrink = sweatRateOzHr * elapsedSinceDrink
        let totalSweat = sweatRateOzHr * (Date().timeIntervalSince(navState.sessionStartDate ?? Date()) / 3600)

        navState.hydrationOzSinceLastDrink = sweatSinceDrink
        navState.hydrationSweatLossOz = totalSweat
        navState.hydrationMinutesSinceDrink = Int(Date().timeIntervalSince(lastDrinkDate) / 60)
        navState.hydrationRecommendedSipOz = tempF > 90 ? 10 : tempF > 80 ? 8 : 6
        navState.hydrationDrinkNow = sweatSinceDrink >= Double(navState.hydrationRecommendedSipOz) * 0.8
        navState.hydrationTotalIntakeOz = max(totalIntakeOz, navState.healthKitWaterIntakeTodayOz)
    }

    private func startSolarTracking() {
        solarTimer?.invalidate()
        solarTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateSolarPosition(location: self.lastKnownLocation)
            }
        }
    }

    private func updateSolarPosition(location: CLLocation?) {
        guard let navState else { return }
        guard let location else { return }
        let (elevation, azimuth) = NavWidgetSolarPosition.compute(date: Date(), lat: location.coordinate.latitude, lon: location.coordinate.longitude)
        navState.solarElevationDegrees = elevation
        navState.solarAzimuthDegrees = azimuth
        let delta = (azimuth - navState.headingDegrees + 360).truncatingRemainder(dividingBy: 360)
        if elevation < 10 {
            navState.sunRelativeToHeading = .overhead
        } else {
            switch delta {
            case 315...360, 0..<45: navState.sunRelativeToHeading = .ahead
            case 45..<135: navState.sunRelativeToHeading = .rightShoulder
            case 135..<225: navState.sunRelativeToHeading = .behind
            default: navState.sunRelativeToHeading = .leftShoulder
            }
        }
        navState.shadowLengthLabel = elevation > 60 ? "short" : elevation > 30 ? "moderate" : elevation > 10 ? "long" : "very long"
        navState.sunsetTimeLabel = sunsetLabel(date: Date(), lat: location.coordinate.latitude, lon: location.coordinate.longitude)
    }

    private func sunsetLabel(date: Date, lat: Double, lon: Double) -> String {
        let calendar = Calendar.current
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let b = (360.0 / 365.0) * Double(dayOfYear - 81) * .pi / 180
        let eot = 9.87 * sin(2 * b) - 7.53 * cos(b) - 1.5 * sin(b)
        let declination = 23.45 * sin(b) * .pi / 180
        let latRad = lat * .pi / 180
        let cosHourAngle = -tan(latRad) * tan(declination)
        guard cosHourAngle >= -1, cosHourAngle <= 1 else { return "" }
        let hourAngle = acos(cosHourAngle) * 180 / .pi
        let solarNoon = 12.0 - (lon / 15.0) - (eot / 60.0)
        let sunsetDecimal = solarNoon + hourAngle / 15.0
        let hour = Int(floor(sunsetDecimal))
        let minute = Int(((sunsetDecimal - Double(hour)) * 60).rounded())
        guard let sunset = calendar.date(bySettingHour: ((hour % 24) + 24) % 24, minute: min(max(minute, 0), 59), second: 0, of: date) else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: sunset)
    }

    private func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private func dictDouble(_ dict: [String: AnyCodableValue], _ key: String) -> Double? {
        switch dict[key] {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    private func dictInt(_ dict: [String: AnyCodableValue], _ key: String) -> Int? {
        switch dict[key] {
        case .int(let i): return i
        case .double(let d): return Int(d.rounded())
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    private func dictString(_ dict: [String: AnyCodableValue], _ key: String) -> String? {
        switch dict[key] {
        case .string(let s): return s
        case .int(let i): return "\(i)"
        case .double(let d): return "\(d)"
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    private func dictBool(_ dict: [String: AnyCodableValue], _ key: String) -> Bool? {
        switch dict[key] {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .string(let s): return ["true", "1", "yes"].contains(s.lowercased())
        default: return nil
        }
    }

    private func dictDict(_ dict: [String: AnyCodableValue], _ key: String) -> [String: AnyCodableValue]? {
        guard case .dict(let nested)? = dict[key] else { return nil }
        return nested
    }

    private func dictArray(_ dict: [String: AnyCodableValue], _ key: String) -> [AnyCodableValue]? {
        guard case .array(let values)? = dict[key] else { return nil }
        return values
    }

    private func laneGuidance(from dict: [String: AnyCodableValue]) -> LaneGuidance? {
        guard let laneValues = dictArray(dict, "lanes"), !laneValues.isEmpty else { return nil }
        let lanes: [LaneGuidance.Lane] = laneValues.compactMap { value in
            guard case .dict(let laneDict) = value else { return nil }
            let directions = (dictArray(laneDict, "directions") ?? []).compactMap { directionValue -> LaneGuidance.LaneDirection? in
                guard case .string(let raw) = directionValue else { return nil }
                return laneDirection(from: raw)
            }
            guard !directions.isEmpty else { return nil }
            return LaneGuidance.Lane(
                directions: directions,
                isRecommended: dictBool(laneDict, "recommended") ?? dictBool(laneDict, "is_recommended") ?? false
            )
        }
        guard !lanes.isEmpty else { return nil }
        return LaneGuidance(lanes: lanes, instructionText: dictString(dict, "text") ?? dictString(dict, "instruction_text") ?? "")
    }

    private func laneDirection(from raw: String) -> LaneGuidance.LaneDirection? {
        switch raw.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "straight", "through": return .straight
        case "left": return .left
        case "right": return .right
        case "slight_left": return .slightLeft
        case "slight_right": return .slightRight
        case "uturn", "u_turn": return .uTurn
        default: return nil
        }
    }

    private func shadeSource(from raw: String) -> ShadeSource {
        switch raw.lowercased() {
        case "canopy", "tree", "trees": return .canopy
        case "building", "buildings", "structure", "awning": return .building
        case "none", "open": return .none
        default: return .mixed
        }
    }

    private func aqiCategory(from raw: String?, fallbackValue: Int) -> LiveNavState.AQICategory {
        guard let raw else { return navWidgetAQICategory(for: fallbackValue) }
        switch raw.lowercased().replacingOccurrences(of: " ", with: "") {
        case "good": return .good
        case "moderate": return .moderate
        case "sensitivegroups", "unhealthyforsensitivegroups": return .sensitiveGroups
        case "unhealthy": return .unhealthy
        case "veryunhealthy": return .veryUnhealthy
        case "hazardous": return .hazardous
        default: return navWidgetAQICategory(for: fallbackValue)
        }
    }

    private func pollenLevel(from raw: String?) -> LiveNavState.PollenLevel? {
        guard let raw else { return nil }
        switch raw.lowercased().replacingOccurrences(of: " ", with: "") {
        case "low": return .low
        case "moderate": return .moderate
        case "high": return .high
        case "veryhigh": return .veryHigh
        default: return nil
        }
    }

    private func sunRelative(from raw: String?) -> LiveNavState.SunRelativePosition? {
        guard let raw else { return nil }
        return LiveNavState.SunRelativePosition(rawValue: raw)
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
