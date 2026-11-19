import SwiftUI
import CoreLocation

// MARK: - ActiveNavigationView
/// Google-Maps-backed live navigation shell that uses the spec-oriented
/// NavigationSessionManager + HUD stack while keeping camera control in AppState.
struct ActiveNavigationView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var preferences: UserPreferences
    @EnvironmentObject var logStore: TripLogStore

    @State private var sessionManager = NavigationSessionManager()
    @State private var voiceManager = VoiceGuidanceManager()
    @State private var autoRecenterTask: Task<Void, Never>?
    @State private var rerouteTask: Task<Void, Never>?
    @State private var reverseGeocodeTask: Task<Void, Never>?
    @State private var showStillNavigatingAlert = false
    @State private var stoppedAt: Date?
    @State private var isLowPowerMode = false
    @State private var currentStreetName = "On route"
    @State private var coordinateThrottler = CoordinateThrottler()
    @State private var sessionStartedAt = Date()
    @State private var speedSampleSumMPH: Double = 0
    @State private var speedSampleCount: Int = 0
    @State private var latestShadeRouteSegments: [RouteSegment] = []
    @State private var didRecordCompletedJourney = false

    private var instantShadeTelemetryEnabled: Bool {
        appState.selectedRoute.map {
            $0.shadeSegmentColoringEnabled || !$0.shadeSegments.isEmpty || $0.shadeScore > 0
        } ?? false
    }

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()

            // Live position is drawn once, by ComfortHaloMarker on the GMSMapView
            // layer (see MapLayerCoordinator.updateLiveState). A second SwiftUI
            // "you are here" overlay used to be layered on top here — it drew its
            // own blue dot with a heading arrow, duplicating ComfortHaloMarker's
            // plain dot and producing two simultaneous location indicators during
            // live navigation. Removed; do not reintroduce without removing the
            // GMSMarker-based indicator first.

            NavigationHUDView(
                sessionManager: sessionManager,
                voiceManager: voiceManager,
                isFreeLook: Binding(
                    get: { appState.navigationFreeLook },
                    set: { appState.navigationFreeLook = $0 }
                ),
                onEndNavigation: endNavigation,
                onRecenter: recenterCamera,
                onOverview: showRouteOverview,
                gpsSignalLost: sessionManager.gpsSignalLost,
                isLowPowerMode: isLowPowerMode,
                currentStreetName: currentStreetName
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .onAppear { startNavigation() }
        .onDisappear { cleanupNavigation() }
        .onChange(of: locationManager.userLocation) { _, location in
            guard let location else { return }
            handleLocationUpdate(location)
        }
        .onReceive(NotificationCenter.default.publisher(for: .shadeDataRefreshed)) { notification in
            if let segments = notification.object as? [RouteSegment] {
                latestShadeRouteSegments = segments
            }
        }
        .onChange(of: locationManager.heading) { _, heading in
            guard let heading, !appState.navigationFreeLook, !appState.navigationOverviewMode else { return }
            updateCameraHeading(heading.trueHeading)
        }
        .onChange(of: appState.navigationFreeLook) { _, isFreeLook in
            if isFreeLook {
                scheduleAutoRecenter()
            } else {
                autoRecenterTask?.cancel()
                autoRecenterTask = nil
            }
        }
        .onChange(of: sessionManager.progress?.currentStepIndex) { _, idx in
            guard let idx else { return }
            appState.currentStepIndex = idx
            syncNavigationOverlays()
        }
        .onChange(of: sessionManager.progress?.distanceToNextTurn) { _, dist in
            guard let dist, let step = currentStep else { return }
            voiceManager.update(step: step, distanceToTurn: dist, stepIndex: sessionManager.progress?.currentStepIndex ?? 0)
            updateCameraForApproach(dist)
            syncNavigationOverlays()
        }
        .onChange(of: sessionManager.shadeSegments.count) { _, _ in
            syncNavigationOverlays()
        }
        .onChange(of: sessionManager.activeAlerts.count) { _, _ in
            if sessionManager.activeAlerts.last?.type == .shadeGap {
                voiceManager.speakShadeTransition(entering: false)
            }
        }
        .onChange(of: sessionManager.state) { _, state in
            appState.navigationRerouting = state.isRerouting
            switch state {
            case .arrived:
                recordCompletedJourneyIfNeeded(forceComplete: true)
                voiceManager.speakArrival(destinationName: appState.selectedDestination?.name ?? "your destination")
                appState.activeSheet = .arrival

            case .rerouting:
                requestRerouteIfNeeded()

            default:
                break
            }
        }
        .onChange(of: appState.selectedRoute?.id) { _, _ in
            handleRouteChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .alert("Are you still navigating?", isPresented: $showStillNavigatingAlert) {
            Button("Yes, continue") { stoppedAt = nil }
            Button("End navigation", role: .destructive) { endNavigation() }
        }
    }

    // MARK: - Lifecycle

    private func startNavigation() {
        sessionStartedAt = Date()
        didRecordCompletedJourney = false
        speedSampleSumMPH = 0
        speedSampleCount = 0
        appState.stopLiveNavigation()
        appState.navigationFreeLook = false
        appState.navigationOverviewMode = false
        appState.navigationRerouting = false
        appState.navigationTurnPreviewCoords = []
        appState.navigationShadeSegments = []

        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        locationManager.setNavigating(true)
        locationManager.startUpdatingLocation()
        recenterCamera()

        let origin = appState.userLocation
            ?? locationManager.userLocation?.coordinate
            ?? appState.customOrigin?.coordinate
            ?? appState.selectedRoute?.polylineCoords.first
            ?? appState.activeRouteSteps.first?.coordinate

        guard let destination = appState.selectedDestination,
              !appState.activeRouteSteps.isEmpty,
              let origin
        else {
            sessionManager.state = .error(message: "Route guidance is still preparing. Try Go again in a moment.")
            return
        }

        Task {
            do {
                try await sessionManager.start(
                    origin: origin,
                    destination: destination.coordinate,
                    mode: appState.travelMode,
                    steps: appState.activeRouteSteps,
                    routeID: appState.selectedRoute?.backendRouteID ?? appState.selectedRoute?.id.uuidString,
                    totalElevationGainFt: appState.selectedRoute?.elevationGainFt ?? 0,
                    totalDurationSeconds: TimeInterval((appState.selectedRoute?.durationMinutes ?? 0) * 60),
                    totalDistanceMeters: (appState.selectedRoute?.distanceMiles ?? 0) * Units.metersPerMile,
                    shadeTelemetryEnabled: instantShadeTelemetryEnabled
                )
                syncNavigationOverlays()
            } catch {
                sessionManager.state = .error(message: error.localizedDescription)
            }
        }
    }

    private func cleanupNavigation() {
        autoRecenterTask?.cancel()
        autoRecenterTask = nil
        rerouteTask?.cancel()
        rerouteTask = nil
        reverseGeocodeTask?.cancel()
        reverseGeocodeTask = nil
        sessionManager.disconnect()
        locationManager.setNavigating(false)
        appState.navigationFreeLook = false
        appState.navigationOverviewMode = false
        appState.navigationRerouting = false
        appState.navigationShadeSegments = []
        appState.navigationTurnPreviewCoords = []
    }

    private func endNavigation() {
        recordCompletedJourneyIfNeeded(forceComplete: false)
        cleanupNavigation()
        appState.endNavigation()
    }

    // MARK: - Location / camera

    private func handleLocationUpdate(_ location: CLLocation) {
        let heading = resolvedHeading(from: location)
        let speedMPS = max(0, location.speed)
        if location.speed >= 0 {
            speedSampleSumMPH += speedMPS * 2.23694
            speedSampleCount += 1
        }
        sessionManager.sendLocationUpdate(location: location, heading: heading)
        appState.fetchNearbyPlacesIfNeeded(from: location.coordinate, trigger: .activeNavigation)
        refreshCurrentStreet(for: location)

        if speedMPS < 0.5 {
            if stoppedAt == nil {
                stoppedAt = Date()
            } else if let stoppedAt, Date().timeIntervalSince(stoppedAt) > 120 {
                showStillNavigatingAlert = true
                self.stoppedAt = nil
            }
        } else {
            stoppedAt = nil
        }

        guard !appState.navigationFreeLook, !appState.navigationOverviewMode else { return }
        followCamera(to: location.coordinate, heading: heading, distanceToTurn: sessionManager.progress?.distanceToNextTurn)
    }

    private func followCamera(
        to coordinate: CLLocationCoordinate2D,
        heading: Double,
        distanceToTurn: CLLocationDistance?
    ) {
        let nearTurn = (distanceToTurn ?? 999) < 80
        withAnimation(.easeInOut(duration: 0.45)) {
            appState.cameraPosition = CameraPosition(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                zoom: nearTurn ? 18.2 : 17.2,
                bearing: heading,
                viewingAngle: 45
            )
        }
    }

    private func recenterCamera() {
        autoRecenterTask?.cancel()
        autoRecenterTask = nil
        appState.navigationFreeLook = false
        appState.navigationOverviewMode = false

        if let location = locationManager.userLocation {
            followCamera(
                to: location.coordinate,
                heading: resolvedHeading(from: location),
                distanceToTurn: sessionManager.progress?.distanceToNextTurn
            )
        }
    }

    private func updateCameraForApproach(_ distance: CLLocationDistance) {
        guard !appState.navigationFreeLook,
              !appState.navigationOverviewMode,
              let location = locationManager.userLocation else { return }

        followCamera(
            to: location.coordinate,
            heading: resolvedHeading(from: location),
            distanceToTurn: distance
        )
    }

    private func updateCameraHeading(_ heading: Double) {
        appState.cameraPosition.bearing = heading
    }

    private func showRouteOverview() {
        guard let coords = appState.selectedRoute?.polylineCoords, !coords.isEmpty else { return }
        appState.navigationOverviewMode = true
        appState.navigationFreeLook = true
        appState.fitBoundsRequest = FitBoundsRequest(
            nonce: UUID(),
            coordinates: coords,
            paddingPts: 120
        )
        withAnimation(.easeInOut(duration: 0.4)) {
            appState.cameraPosition.bearing = 0
            appState.cameraPosition.viewingAngle = 0
        }
    }

    private func scheduleAutoRecenter() {
        guard !appState.navigationOverviewMode else { return }
        autoRecenterTask?.cancel()
        autoRecenterTask = Task {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            await MainActor.run {
                guard appState.navigationFreeLook, !appState.navigationOverviewMode else { return }
                recenterCamera()
            }
        }
    }

    // MARK: - Rerouting

    private func requestRerouteIfNeeded() {
        guard rerouteTask == nil else { return }

        rerouteTask = Task {
            appState.isRecalculating = true
            await appState.rerouteFromCurrentLocation()
            await MainActor.run {
                appState.isRecalculating = false
                rerouteTask = nil
            }
        }
    }

    private func handleRouteChanged() {
        guard appState.screenState == .activeNavigation,
              let destination = appState.selectedDestination,
              !appState.activeRouteSteps.isEmpty else { return }

        if appState.navigationRerouting,
           let origin = appState.userLocation ?? locationManager.userLocation?.coordinate {
            Task {
                do {
                    try await sessionManager.start(
                        origin: origin,
                        destination: destination.coordinate,
                        mode: appState.travelMode,
                        steps: appState.activeRouteSteps,
                        routeID: appState.selectedRoute?.backendRouteID ?? appState.selectedRoute?.id.uuidString,
                        totalElevationGainFt: appState.selectedRoute?.elevationGainFt ?? 0,
                        totalDurationSeconds: TimeInterval((appState.selectedRoute?.durationMinutes ?? 0) * 60),
                        totalDistanceMeters: (appState.selectedRoute?.distanceMiles ?? 0) * Units.metersPerMile,
                        shadeTelemetryEnabled: instantShadeTelemetryEnabled
                    )
                } catch {
                    sessionManager.state = .error(message: error.localizedDescription)
                }
                appState.navigationRerouting = false
                syncNavigationOverlays()
            }
        } else {
            sessionManager.updateRoute(
                steps: appState.activeRouteSteps,
                destination: destination.coordinate,
                totalDurationSeconds: TimeInterval((appState.selectedRoute?.durationMinutes ?? 0) * 60),
                totalDistanceMeters: (appState.selectedRoute?.distanceMiles ?? 0) * Units.metersPerMile,
                shadeTelemetryEnabled: instantShadeTelemetryEnabled
            )
            appState.navigationRerouting = false
            syncNavigationOverlays()
        }

        if appState.navigationOverviewMode {
            showRouteOverview()
        } else if !appState.navigationFreeLook {
            recenterCamera()
        }
    }

    // MARK: - Overlay sync

    private func syncNavigationOverlays() {
        appState.navigationShadeSegments = sessionManager.shadeSegments

        guard let progress = sessionManager.progress else {
            appState.navigationTurnPreviewCoords = []
            return
        }

        if progress.distanceToNextTurn < 80 {
            let coords = previewCoordinates(for: progress.currentStep, nextStep: progress.nextStep)
            appState.navigationTurnPreviewCoords = coords
        } else {
            appState.navigationTurnPreviewCoords = []
        }
    }

    private func previewCoordinates(for step: RouteStep, nextStep: RouteStep?) -> [CLLocationCoordinate2D] {
        if step.polylineCoords.count >= 2 {
            return step.polylineCoords
        }

        var coords = [step.coordinate]
        if let next = nextStep {
            coords.append(next.coordinate)
        }
        return coords.count >= 2 ? coords : []
    }

    // MARK: - Helpers

    private var currentStep: RouteStep? {
        sessionManager.progress?.currentStep
    }

    private func resolvedHeading(from location: CLLocation) -> Double {
        if let heading = locationManager.heading?.trueHeading, heading >= 0 {
            return heading
        }
        if location.course >= 0 {
            return location.course
        }
        return appState.cameraPosition.bearing
    }

    private func refreshCurrentStreet(for location: CLLocation) {
        if let cachedStreet = coordinateThrottler.cachedAddress(for: location),
           cachedStreet != currentStreetName {
            withAnimation(.easeInOut(duration: 0.25)) {
                currentStreetName = cachedStreet
            }
        }

        guard coordinateThrottler.shouldGeocode(location) else { return }

        reverseGeocodeTask?.cancel()
        reverseGeocodeTask = Task {
            guard let geocode = await BrightMapsAPI.reverseGeocode(coordinate: location.coordinate) else { return }
            guard !Task.isCancelled else { return }
            let label = geocode.streetAddress.isEmpty ? geocode.formattedAddress : geocode.streetAddress
            guard !label.isEmpty else { return }
            await MainActor.run {
                coordinateThrottler.record(location: location, address: label)
                if currentStreetName != label {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        currentStreetName = label
                    }
                }
            }
        }
    }

    private func recordCompletedJourneyIfNeeded(forceComplete: Bool) {
        guard !didRecordCompletedJourney else { return }
        guard shouldRecordJourney(forceComplete: forceComplete) else { return }
        didRecordCompletedJourney = true
        logCompletedTrip(forceComplete: forceComplete)
        syncCompletedJourneyToBackend(forceComplete: forceComplete)
    }

    private func shouldRecordJourney(forceComplete: Bool) -> Bool {
        guard let metrics = completedTripMetrics(forceComplete: forceComplete) else { return false }
        if forceComplete {
            return metrics.durationSeconds >= 10 || metrics.completedDistanceMiles >= 0.02
        }
        return metrics.durationSeconds >= 120 && metrics.completedDistanceMiles >= 0.10
    }

    private func completedTripMetrics(forceComplete: Bool) -> (completedDistanceMiles: Double, durationSeconds: Int, durationMinutes: Int)? {
        guard let route = appState.selectedRoute else { return nil }
        let elapsedSeconds = max(0, Int(Date().timeIntervalSince(sessionStartedAt)))
        let totalMiles = max(0, route.distanceMiles)
        let completedMiles: Double
        if forceComplete {
            completedMiles = totalMiles
        } else if let remainingMeters = sessionManager.progress?.totalDistanceRemaining {
            let remainingMiles = max(0, remainingMeters / Units.metersPerMile)
            completedMiles = min(totalMiles, max(0, totalMiles - remainingMiles))
        } else {
            completedMiles = 0
        }
        return (
            completedDistanceMiles: completedMiles,
            durationSeconds: elapsedSeconds,
            durationMinutes: max(1, Int(ceil(Double(elapsedSeconds) / 60.0)))
        )
    }

    private func actualCaloriesBurned(route: Route, completedDistanceMiles: Double, durationMinutes: Int) -> Int {
        guard completedDistanceMiles > 0, durationMinutes > 0 else { return 0 }
        let met: Double
        switch appState.travelMode {
        case .walking:
            met = route.elevationGainFt > 120 ? 4.3 : 3.5
        case .bicycling:
            met = appState.bikeAssistMode == .pedal ? 6.8 : 0.0
        case .transit:
            met = 0.0
        }
        guard met > 0 else { return 0 }
        let weightKg = preferences.weightLbs * 0.453592
        let kcal = (met * 3.5 * weightKg / 200.0) * Double(durationMinutes)
        let routeFraction = route.distanceMiles > 0 ? min(1, max(0, completedDistanceMiles / route.distanceMiles)) : 0
        let elevationAdjustment = Double(max(0, route.elevationGainFt)) * routeFraction * (appState.travelMode == .walking ? 0.012 : 0.004)
        return max(1, Int((kcal + elevationAdjustment).rounded()))
    }

    private func logCompletedTrip(forceComplete: Bool) {
        guard let route = appState.selectedRoute else { return }
        guard let metrics = completedTripMetrics(forceComplete: forceComplete) else { return }

        let endDate = Date()
        let destinationName = appState.selectedDestination?.name ?? "Destination"
        let originName = appState.customOrigin?.name ?? "Current location"
        let routeName = route.name ?? "\(originName) -> \(destinationName)"
        let completedDistanceMiles = metrics.completedDistanceMiles
        let durationMinutes = metrics.durationMinutes
        let averageSpeedMPH = speedSampleCount > 0
            ? speedSampleSumMPH / Double(speedSampleCount)
            : completedDistanceMiles / max(Double(durationMinutes) / 60.0, 0.1)
        let averageComfort = route.comfortScore == .placeholder
            ? route.comfortScoreValue
            : Int(route.comfortScore.total.rounded())
        let peakGrade = route.elevationProfile.map { abs($0.grade) }.max()
            ?? (Double(route.elevationGainFt) / max(route.distanceMiles * 5280, 1) * 100)
        let weather = appState.weatherData
        let weatherSummary = "\(weather.weatherCode == 0 ? "Sunny" : "Weather") - \(Int(weather.tempF.rounded()))°F - UV \(Int(weather.uvIndex.rounded()))"
        let traveledShadeSegments = latestShadeRouteSegments.isEmpty
            ? []
            : Array(latestShadeRouteSegments.prefix(max(1, min(latestShadeRouteSegments.count, appState.currentStepIndex + 1))))
        let tripAverageShade = weightedShadeAverage(traveledShadeSegments) ?? route.shadeScore
        let shadeSources = traveledShadeSegments.map { $0.shadeSource.normalized }
        let dominantShadeSource = Dictionary(grouping: shadeSources, by: { $0 })
            .mapValues(\.count)
            .max(by: { $0.value < $1.value })?.key.rawValue ?? ""
        let shadeConfidence = traveledShadeSegments.isEmpty
            ? 1.0
            : traveledShadeSegments.map(\.shadeConfidence).reduce(0, +) / Double(traveledShadeSegments.count)

        let entry = TripLogEntry(
            routeName: routeName,
            originName: originName,
            destinationName: destinationName,
            startedAt: sessionStartedAt,
            endedAt: endDate,
            distanceMiles: completedDistanceMiles,
            durationMinutes: durationMinutes,
            averageShadePercent: tripAverageShade,
            averageComfortScore: averageComfort,
            caloriesBurned: actualCaloriesBurned(route: route, completedDistanceMiles: completedDistanceMiles, durationMinutes: durationMinutes),
            averageSpeedMPH: averageSpeedMPH,
            peakGradePercent: peakGrade,
            transportMode: appState.travelMode.rawValue,
            weatherSummary: weatherSummary,
            encodedPolyline: GooglePolylineEncoder.encode(route.polylineCoords),
            dominantShadeSource: dominantShadeSource,
            shadeDataConfidence: shadeConfidence
        )

        logStore.addEntry(entry)
    }

    private func syncCompletedJourneyToBackend(forceComplete: Bool) {
        guard FeatureGate.isEnabled(.journeyHistory),
              let route = appState.selectedRoute else { return }
        guard let metrics = completedTripMetrics(forceComplete: forceComplete) else { return }
        let routeID = route.backendRouteID ?? route.id.uuidString

        Task {
            try? await BrightMapsAPI.completeJourney(
                routeID: routeID,
                actualDurationSeconds: max(1, metrics.durationSeconds),
                actualDistanceMeters: metrics.completedDistanceMiles * Units.metersPerMile,
                completedAt: Date(),
                authToken: appState.sessionToken
            )
        }
    }

    private func weightedShadeAverage(_ segments: [RouteSegment]) -> Double? {
        guard !segments.isEmpty else { return nil }
        let totalDistance = segments.map(\.distanceMiles).reduce(0, +)
        guard totalDistance > 0 else {
            return segments.map(\.shadePercent).reduce(0, +) / Double(segments.count)
        }
        return segments.map { $0.shadePercent * $0.distanceMiles }.reduce(0, +) / totalDistance
    }
}

final class CoordinateThrottler {
    private let minimumDistance: CLLocationDistance
    private let minimumInterval: TimeInterval
    private var lastGeocodedLocation: CLLocation?
    private var lastGeocodedAt: Date = .distantPast
    private var lastResolvedAddress: String?

    init(minimumDistance: CLLocationDistance = 15, minimumInterval: TimeInterval = 5) {
        self.minimumDistance = minimumDistance
        self.minimumInterval = minimumInterval
    }

    func cachedAddress(for location: CLLocation) -> String? {
        guard let lastGeocodedLocation,
              location.distance(from: lastGeocodedLocation) <= minimumDistance else {
            return nil
        }
        return lastResolvedAddress
    }

    func shouldGeocode(_ location: CLLocation) -> Bool {
        guard let lastGeocodedLocation else { return true }
        guard location.distance(from: lastGeocodedLocation) > minimumDistance else { return false }
        return Date().timeIntervalSince(lastGeocodedAt) >= minimumInterval
    }

    func record(location: CLLocation, address: String) {
        lastGeocodedLocation = location
        lastGeocodedAt = Date()
        lastResolvedAddress = address
    }
}

// MARK: - Preview

#Preview {
    let state = AppState()
    state.activeRouteSteps = RouteStep.demoSteps
    state.selectedRoute = Route.sampleRoutes[0]
    state.selectedDestination = Place.hardcodedPlaces[1]
    return ZStack {
        Color.sheetBackground.ignoresSafeArea()
        ActiveNavigationView()
            .environmentObject(state)
            .environmentObject(LocationManager())
            .environmentObject(UserPreferences())
            .environmentObject(TripLogStore())
    }
}
