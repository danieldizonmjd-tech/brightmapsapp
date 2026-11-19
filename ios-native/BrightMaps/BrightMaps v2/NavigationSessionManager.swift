import Foundation
import CoreLocation
import Combine

// MARK: - NavigationSessionManager
/// Spec-oriented live navigation state machine adapted to BrightMaps's existing
/// backend protocol and Google Maps SDK presentation layer.
@MainActor
@Observable
final class NavigationSessionManager {

    var state: NavigationState = .idle
    var progress: RouteProgress?
    var shadeSegments: [ShadeSegment] = []
    var activeAlerts: [NavComfortAlert] = []
    var shadeRerouteSuggestion: ShadeRerouteSuggestion?
    var shadeTelemetryAvailable: Bool = false
    var gpsSignalLost: Bool = false
    var isLowPowerMode: Bool = false
    var latestLivePayload: NavUpdatePayload?
    var liveWidgetRevision: Int = 0

    private let client: NavWebSocketClient
    private var cancellables: Set<AnyCancellable> = []

    private var currentSessionId: String?
    private var steps: [RouteStep] = []
    private var destination: CLLocationCoordinate2D?
    private var travelMode: TravelMode = .walking

    private var pendingLocation: CLLocation?
    private var pendingHeading: Double = 0
    private var pendingAccuracy: Double = 10
    // CLLocation.speed is derived from consecutive raw GPS fixes, so a few
    // meters of positional jitter between updates — normal even standing
    // still — can read as a spurious 1-3+ m/s spike. estimateRemainingTime()
    // switches to a speed-divided ETA once speed crosses 0.8 m/s, so feeding
    // it the raw per-fix value made the ETA swing by whole minutes between
    // ticks while stationary. Smoothing with an EMA absorbs single-fix noise
    // so a real stop/start in walking pace still shows up (within a couple
    // updates) without one noisy fix flipping the estimate.
    private var smoothedSpeed: CLLocationSpeed = 0
    private var routeElevationGainFt: Int = 0
    private var plannedRouteDurationSeconds: TimeInterval = 0
    private var plannedRouteDistanceMeters: CLLocationDistance = 0
    private var locationTimer: Timer?
    private var shadeRefreshTimer: Timer?
    private var lastLocationSentAt: Date = .distantPast
    private var lastLocationReceivedAt: Date = .distantPast

    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts: Int = 0
    private let maxReconnectDelay: TimeInterval = 30

    private var fallbackStepIndex: Int = 0
    private var lastSyntheticAlertId: String?
    private var lastKnownComfortScore: Double = 0.8

    // Polyline projection cache — rebuilt whenever `steps` changes. Lets us measure
    // along-route distance instead of crow-flies distance to the next maneuver coordinate.
    private var routePolyline: [CLLocationCoordinate2D] = []
    private var cumulativeRouteDistance: [CLLocationDistance] = []  // cumulativeRouteDistance[i] = distance from polyline[0] to polyline[i]
    private var stepEndDistanceFromStart: [CLLocationDistance] = []  // stepEndDistanceFromStart[i] = arc distance from route start to step i's end coordinate

    private func rebuildPolylineCache() {
        routePolyline = []
        cumulativeRouteDistance = []
        stepEndDistanceFromStart = Array(repeating: 0, count: steps.count)
        guard !steps.isEmpty else { return }
        // Concatenate step polylines, deduping the joining vertex between consecutive steps.
        for (i, step) in steps.enumerated() {
            let coords = step.polylineCoords.isEmpty ? [step.coordinate] : step.polylineCoords
            let startIdx: Int = (i > 0 && !routePolyline.isEmpty && !coords.isEmpty
                                 && abs(routePolyline.last!.latitude - coords.first!.latitude) < 1e-7
                                 && abs(routePolyline.last!.longitude - coords.first!.longitude) < 1e-7)
                                ? 1 : 0
            if startIdx < coords.count {
                routePolyline.append(contentsOf: coords[startIdx...])
            }
            stepEndDistanceFromStart[i] = 0  // placeholder; filled below after cumulative built
        }
        // Build cumulative distance array.
        cumulativeRouteDistance = Array(repeating: 0, count: routePolyline.count)
        for j in 1..<routePolyline.count {
            let a = CLLocation(latitude: routePolyline[j-1].latitude, longitude: routePolyline[j-1].longitude)
            let b = CLLocation(latitude: routePolyline[j].latitude, longitude: routePolyline[j].longitude)
            cumulativeRouteDistance[j] = cumulativeRouteDistance[j-1] + a.distance(from: b)
        }
        // Map each step's end coordinate to its cumulative distance.
        for (i, step) in steps.enumerated() {
            let endCoord = step.polylineCoords.last ?? step.coordinate
            let proj = projectOntoPolyline(CLLocation(latitude: endCoord.latitude, longitude: endCoord.longitude))
            stepEndDistanceFromStart[i] = proj.distanceFromStart
        }
    }

    /// Projects a point onto the route polyline. Returns the closest point's segment index,
    /// the projected coordinate, and the arc-distance from the route start to that projection.
    private struct PolylineProjection {
        let segmentIndex: Int
        let projected: CLLocationCoordinate2D
        let distanceFromStart: CLLocationDistance
        let distanceToPolyline: CLLocationDistance
    }

    private func projectOntoPolyline(_ point: CLLocation) -> PolylineProjection {
        guard routePolyline.count >= 2 else {
            let coord = routePolyline.first ?? CLLocationCoordinate2D(latitude: point.coordinate.latitude, longitude: point.coordinate.longitude)
            return PolylineProjection(segmentIndex: 0, projected: coord, distanceFromStart: 0, distanceToPolyline: 0)
        }
        var best = PolylineProjection(
            segmentIndex: 0, projected: routePolyline[0],
            distanceFromStart: 0, distanceToPolyline: .greatestFiniteMagnitude
        )
        // Treat each segment as flat-earth for projection (acceptable for <1km segments).
        // Convert lat/lng deltas to meters via local scale.
        let latToM = 111_320.0
        let lngToM = 111_320.0 * cos(point.coordinate.latitude * .pi / 180.0)
        let px = point.coordinate.longitude * lngToM
        let py = point.coordinate.latitude * latToM
        for j in 0..<(routePolyline.count - 1) {
            let a = routePolyline[j]
            let b = routePolyline[j+1]
            let ax = a.longitude * lngToM, ay = a.latitude * latToM
            let bx = b.longitude * lngToM, by = b.latitude * latToM
            let dx = bx - ax, dy = by - ay
            let segLen2 = dx*dx + dy*dy
            let t: Double = segLen2 < 1e-9 ? 0 : max(0, min(1, ((px-ax)*dx + (py-ay)*dy) / segLen2))
            let projX = ax + t*dx, projY = ay + t*dy
            let dToSeg = hypot(projX - px, projY - py)
            if dToSeg < best.distanceToPolyline {
                let projLng = projX / lngToM
                let projLat = projY / latToM
                let segLen = sqrt(segLen2)
                let segArcStart = cumulativeRouteDistance[j]
                let segArcEnd = cumulativeRouteDistance[j+1]
                let arcAtProj = segArcStart + t * (segArcEnd - segArcStart)
                best = PolylineProjection(
                    segmentIndex: j,
                    projected: CLLocationCoordinate2D(latitude: projLat, longitude: projLng),
                    distanceFromStart: arcAtProj,
                    distanceToPolyline: dToSeg
                )
                _ = segLen
            }
        }
        return best
    }

    init(client: NavWebSocketClient) {
        self.client = client
        bindClient()
    }

    convenience init() {
        self.init(client: NavWebSocketClient())
    }

    func start(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        mode: TravelMode,
        steps: [RouteStep],
        routeID: String? = nil,
        totalElevationGainFt: Int = 0,
        totalDurationSeconds: TimeInterval = 0,
        totalDistanceMeters: CLLocationDistance = 0,
        shadeTelemetryEnabled: Bool = false
    ) async throws {
        disconnect()

        self.steps = steps
        self.destination = destination
        self.travelMode = mode
        self.fallbackStepIndex = 0
        self.routeElevationGainFt = totalElevationGainFt
        self.plannedRouteDurationSeconds = max(0, totalDurationSeconds)
        self.plannedRouteDistanceMeters = max(0, totalDistanceMeters)
        self.shadeTelemetryAvailable = shadeTelemetryEnabled
        self.shadeSegments = shadeTelemetryEnabled ? buildShadeSegments(from: steps) : []
        self.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        self.state = .loading
        rebuildPolylineCache()
        if plannedRouteDistanceMeters <= 0 {
            plannedRouteDistanceMeters = cumulativeRouteDistance.last ?? 0
        }

        let sessionId = try await client.startSession(
            origin: origin,
            destination: destination,
            mode: mode.liveNavMode,
            routeID: routeID,
            segments: buildSegments(from: steps)
        )

        currentSessionId = sessionId
        reconnectAttempts = 0
        startLocationTimer()
        startShadeRefreshTimer()
        recomputeProgress()
    }

    func connect(
        sessionId: String,
        steps: [RouteStep],
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        mode: TravelMode,
        shadeTelemetryEnabled: Bool = false
    ) {
        disconnect()
        self.currentSessionId = sessionId
        self.steps = steps
        self.destination = destination
        self.travelMode = mode
        self.plannedRouteDurationSeconds = steps.reduce(0) { $0 + max(0, Double($1.durationSeconds)) }
        self.shadeTelemetryAvailable = shadeTelemetryEnabled
        self.shadeSegments = shadeTelemetryEnabled ? buildShadeSegments(from: steps) : []
        self.state = .loading
        rebuildPolylineCache()
        self.plannedRouteDistanceMeters = cumulativeRouteDistance.last ?? 0
        startLocationTimer()
        startShadeRefreshTimer()
        Task {
            await client.connect(sessionId: sessionId)
        }
    }

    func updateRoute(
        steps: [RouteStep],
        destination: CLLocationCoordinate2D,
        totalDurationSeconds: TimeInterval = 0,
        totalDistanceMeters: CLLocationDistance = 0,
        shadeTelemetryEnabled: Bool = false
    ) {
        self.steps = steps
        self.destination = destination
        self.plannedRouteDurationSeconds = max(0, totalDurationSeconds)
        self.plannedRouteDistanceMeters = max(0, totalDistanceMeters)
        self.fallbackStepIndex = min(fallbackStepIndex, max(steps.count - 1, 0))
        self.shadeTelemetryAvailable = shadeTelemetryEnabled
        self.shadeSegments = shadeTelemetryEnabled ? buildShadeSegments(from: steps) : []
        rebuildPolylineCache()
        if plannedRouteDistanceMeters <= 0 {
            plannedRouteDistanceMeters = cumulativeRouteDistance.last ?? 0
        }
        finishReroute()
        startShadeRefreshTimer()
        recomputeProgress()
    }

    func finishReroute() {
        shadeRerouteSuggestion = nil
        if let progress {
            state = .navigating(progress: progress)
        }
    }

    /// Converts a server-computed reroute segment into a displayable step.
    /// The segment only carries a combined instruction string (no separate
    /// maneuver type), so the turn icon is inferred from the text — the
    /// same kind of prefix matching NextStepBannerView already does for
    /// display compaction.
    private func routeStep(from segment: NavSegmentScore) -> RouteStep {
        let coords = segment.geometry?.map(\.coordinate) ?? []
        let text = segment.instruction.isEmpty ? "Continue on route" : segment.instruction
        return RouteStep(
            instruction: text,
            streetName: "",
            distanceMeters: Int(segment.distanceM.rounded()),
            durationSeconds: Int(segment.durationS.rounded()),
            maneuver: Self.inferManeuver(from: text),
            coordinate: coords.first ?? destination ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
            polylineCoords: coords,
            travelMode: travelMode.rawValue
        )
    }

    private static func inferManeuver(from instruction: String) -> Maneuver {
        let text = instruction.lowercased()
        if text.hasPrefix("arrive") { return .arrive }
        if text.hasPrefix("head") { return .depart }
        if text.contains("sharp left") { return .turnSharpLeft }
        if text.contains("sharp right") { return .turnSharpRight }
        if text.contains("slight left") { return .turnSlightLeft }
        if text.contains("slight right") { return .turnSlightRight }
        if text.contains("left") { return .turnLeft }
        if text.contains("right") { return .turnRight }
        return .straight
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        locationTimer?.invalidate()
        locationTimer = nil
        shadeRefreshTimer?.invalidate()
        shadeRefreshTimer = nil
        currentSessionId = nil
        state = .idle
        client.disconnect()
        steps = []
        destination = nil
        pendingLocation = nil
        smoothedSpeed = 0
        plannedRouteDurationSeconds = 0
        plannedRouteDistanceMeters = 0
        progress = nil
        shadeSegments = []
        activeAlerts = []
        shadeRerouteSuggestion = nil
        latestLivePayload = nil
        liveWidgetRevision = 0
        gpsSignalLost = false
        lastSyntheticAlertId = nil
        routePolyline = []
        cumulativeRouteDistance = []
        stepEndDistanceFromStart = []
    }

    func sendLocationUpdate(location: CLLocation, heading: Double) {
        pendingLocation = location
        pendingHeading = heading
        pendingAccuracy = location.horizontalAccuracy > 0 ? location.horizontalAccuracy : 10
        lastLocationReceivedAt = Date()
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        let rawSpeed = max(0, location.speed)
        smoothedSpeed = smoothedSpeed <= 0 ? rawSpeed : (0.3 * rawSpeed + 0.7 * smoothedSpeed)

        gpsSignalLost = location.horizontalAccuracy < 0 || location.horizontalAccuracy > 80
        advanceLocalStepIfNeeded(location)
        recomputeProgress()
    }

    func requestReroute() {
        guard progress != nil else { return }
        state = .rerouting
    }

    /// Applies a suggested shade-reroute the user tapped "Switch route" on.
    /// This used to just set `state = .rerouting` with nothing to apply —
    /// the suggestion carried no route data, so accepting it did nothing
    /// visible.
    func acceptShadeReroute(routeId: String) {
        guard let suggestion = shadeRerouteSuggestion,
              suggestion.alternativeRouteId == routeId,
              let destination else { return }
        shadeRerouteSuggestion = nil
        state = .rerouting
        let newSteps = suggestion.segments.map(routeStep(from:))
        updateRoute(
            steps: newSteps,
            destination: destination,
            totalDurationSeconds: suggestion.segments.reduce(0) { $0 + $1.durationS },
            totalDistanceMeters: suggestion.segments.reduce(0) { $0 + $1.distanceM },
            shadeTelemetryEnabled: shadeTelemetryAvailable
        )
    }

    /// Dismisses a shade-reroute suggestion without switching — the user
    /// keeps navigating on the current route.
    func declineShadeReroute() {
        shadeRerouteSuggestion = nil
    }

    // MARK: - Client binding

    private func bindClient() {
        client.$connectionState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connectionState in
                self?.handleConnectionState(connectionState)
            }
            .store(in: &cancellables)

        client.$currentComfortScore
            .receive(on: DispatchQueue.main)
            .sink { [weak self] score in
                self?.lastKnownComfortScore = max(0, min(1, score / 100))
                self?.recomputeProgress()
            }
            .store(in: &cancellables)

        client.$currentSegmentIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] index in
                self?.fallbackStepIndex = max(self?.fallbackStepIndex ?? 0, index)
                self?.recomputeProgress()
            }
            .store(in: &cancellables)

        client.$distanceToDestinationMeters
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.recomputeProgress()
            }
            .store(in: &cancellables)

        client.$activeAlerts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] alerts in
                self?.mergeAlerts(baseAlerts: alerts)
            }
            .store(in: &cancellables)

        client.$rerouteProposal
            .receive(on: DispatchQueue.main)
            .sink { [weak self] proposal in
                self?.handleRerouteProposal(proposal)
            }
            .store(in: &cancellables)

        client.$lastUpdate
            .receive(on: DispatchQueue.main)
            .sink { [weak self] update in
                self?.handleNavUpdate(update)
            }
            .store(in: &cancellables)
    }

    private func handleConnectionState(_ connectionState: NavWebSocketClient.ConnectionState) {
        switch connectionState {
        case .connected:
            reconnectAttempts = 0
            reconnectTask?.cancel()
            reconnectTask = nil
            recomputeProgress()
            if let progress, !state.isRerouting, state != .arrived {
                state = .navigating(progress: progress)
            }

        case .connecting:
            if state != .arrived && state != .idle {
                state = .loading
            }

        case .disconnected, .error:
            guard currentSessionId != nil, state != .idle, state != .arrived else { return }
            scheduleReconnect()
        }
    }

    private func handleNavUpdate(_ update: NavUpdate?) {
        guard let update else { return }
        latestLivePayload = update.payload
        liveWidgetRevision &+= 1

        switch update.type {
        case .arrival:
            state = .arrived

        case .rerouteForced:
            // A forced reroute means the user is already off the mapped
            // route — this must resolve immediately, not wait for the user
            // to tap something. Previously this only set `state = .rerouting`
            // with nothing that ever cleared it: no server payload ever
            // carried a real replacement route, so any real-world deviation
            // (an easy 50m — a different crosswalk, a shortcut, GPS drift)
            // permanently stranded live navigation for the rest of the
            // session. The backend now sends real replacement segments when
            // it can compute them; apply them via the same updateRoute/
            // finishReroute path already used for a normal route swap. If it
            // couldn't compute one, fall back to resuming guidance on the
            // existing route rather than leaving the user stuck.
            state = .rerouting
            if let proposal = update.payload.rerouteProposal(),
               let segments = proposal.segments, !segments.isEmpty,
               let destination {
                let newSteps = segments.map(routeStep(from:))
                updateRoute(
                    steps: newSteps,
                    destination: destination,
                    totalDurationSeconds: segments.reduce(0) { $0 + $1.durationS },
                    totalDistanceMeters: segments.reduce(0) { $0 + $1.distanceM },
                    shadeTelemetryEnabled: shadeTelemetryAvailable
                )
            } else {
                finishReroute()
            }

        case .rerouteAvailable:
            // Only surface the suggestion if there's an actual route to
            // switch to on accept — otherwise "Switch route" would have
            // nothing to apply.
            if let proposal = update.payload.rerouteProposal(),
               let segments = proposal.segments, !segments.isEmpty,
               travelMode == .walking {
                shadeRerouteSuggestion = ShadeRerouteSuggestion(
                    alternativeRouteId: proposal.proposalId,
                    additionalTimeSeconds: proposal.timeDeltaS,
                    additionalShade: max(0, proposal.scoreDelta / 100),
                    message: proposal.summary,
                    segments: segments
                )
            }

        case .segmentAdvance, .positionAck, .comfortUpdate, .sessionStarted:
            recomputeProgress()

        default:
            break
        }
    }

    private func handleRerouteProposal(_ proposal: NavRerouteProposal?) {
        guard let proposal, travelMode == .walking,
              let segments = proposal.segments, !segments.isEmpty else { return }
        shadeRerouteSuggestion = ShadeRerouteSuggestion(
            alternativeRouteId: proposal.proposalId,
            additionalTimeSeconds: proposal.timeDeltaS,
            additionalShade: max(0, proposal.scoreDelta / 100),
            message: proposal.summary,
            segments: segments
        )
    }

    // MARK: - Outbound position loop

    private func startLocationTimer() {
        locationTimer?.invalidate()
        locationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.sendPendingLocationIfNeeded()
                self.refreshSignalState()
            }
        }
    }

    private func startShadeRefreshTimer() {
        shadeRefreshTimer?.invalidate()
        shadeRefreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.steps.isEmpty else { return }
                self.shadeSegments = self.shadeTelemetryAvailable ? self.buildShadeSegments(from: self.steps) : []
                self.recomputeProgress()
            }
        }
    }

    private func refreshSignalState() {
        guard state != .idle, state != .arrived else { return }
        if Date().timeIntervalSince(lastLocationReceivedAt) > 4 {
            gpsSignalLost = true
        }
    }

    private func sendPendingLocationIfNeeded() async {
        guard let pendingLocation else { return }

        let sendInterval = isLowPowerMode ? 2.0 : 1.0
        guard Date().timeIntervalSince(lastLocationSentAt) >= sendInterval else { return }

        let outboundLocation = CLLocation(
            coordinate: pendingLocation.coordinate,
            altitude: pendingLocation.altitude,
            horizontalAccuracy: pendingLocation.horizontalAccuracy,
            verticalAccuracy: pendingLocation.verticalAccuracy,
            course: pendingHeading.isFinite ? pendingHeading : pendingLocation.course,
            speed: max(0, pendingLocation.speed),
            timestamp: pendingLocation.timestamp
        )

        lastLocationSentAt = Date()
        await client.sendPosition(outboundLocation)
    }

    // MARK: - Progress derivation

    private func recomputeProgress() {
        guard !steps.isEmpty else {
            progress = nil
            return
        }

        let currentIndex = min(max(fallbackStepIndex, 0), steps.count - 1)
        let currentStep = steps[currentIndex]
        let nextStep = (currentIndex + 1 < steps.count) ? steps[currentIndex + 1] : nil
        let lookaheadSteps = buildLookahead(from: currentIndex)
        // Smoothed, not the raw per-fix CLLocation.speed — see the note on
        // smoothedSpeed's declaration for why the raw value made the ETA and
        // pace widgets swing wildly while stationary.
        let currentSpeed = max(0, smoothedSpeed)

        let distanceToNextTurn = currentDistanceToTurn(for: currentStep)
        let fallbackDistance = fallbackRemainingDistance(from: currentIndex)
        let reportedDistance = client.distanceToDestinationMeters
        let totalDistanceRemaining = (reportedDistance ?? 0) > 5
            ? max(0, reportedDistance ?? 0)
            : fallbackDistance
        let estimatedTimeRemaining = estimateRemainingTime(
            remainingDistance: totalDistanceRemaining,
            currentSpeed: currentSpeed,
            currentIndex: currentIndex
        )
        let comfortScore = lastKnownComfortScore
        let shadePercentageRemaining = remainingShadePercentage(from: currentIndex)
        let elevationProfile = buildElevationProfile(from: currentIndex)
        let isOffRoute = state.isRerouting

        let newProgress = RouteProgress(
            currentStepIndex: currentIndex,
            currentStep: currentStep,
            nextStep: nextStep,
            lookaheadSteps: lookaheadSteps,
            distanceToNextTurn: distanceToNextTurn,
            totalDistanceRemaining: totalDistanceRemaining,
            estimatedTimeRemaining: estimatedTimeRemaining,
            isOffRoute: isOffRoute,
            currentSpeed: currentSpeed,
            currentAccuracyMeters: pendingAccuracy,
            comfortScore: comfortScore,
            shadePercentageRemaining: shadePercentageRemaining,
            elevationProfile: elevationProfile
        )

        progress = newProgress

        if state != .arrived && !state.isRerouting {
            state = .navigating(progress: newProgress)
        }

        maybeEmitShadeWarning(progress: newProgress)
        mergeAlerts(baseAlerts: client.activeAlerts)
    }

    private func currentDistanceToTurn(for currentStep: RouteStep) -> CLLocationDistance {
        guard let location = pendingLocation else {
            return max(0, Double(currentStep.distanceMeters))
        }
        // Use along-route arc distance (projected onto polyline) instead of crow-flies.
        if !routePolyline.isEmpty, fallbackStepIndex < stepEndDistanceFromStart.count {
            let proj = projectOntoPolyline(location)
            let stepEndArc = stepEndDistanceFromStart[fallbackStepIndex]
            let arcRemaining = stepEndArc - proj.distanceFromStart
            return max(0, arcRemaining)
        }
        // Fallback to crow-flies if polyline cache isn't ready.
        let turnLocation = CLLocation(
            latitude: currentStep.coordinate.latitude,
            longitude: currentStep.coordinate.longitude
        )
        return location.distance(from: turnLocation)
    }

    private func fallbackRemainingDistance(from currentIndex: Int) -> CLLocationDistance {
        if let location = pendingLocation,
           let totalRouteDistance = cumulativeRouteDistance.last,
           totalRouteDistance > 0 {
            let projection = projectOntoPolyline(location)
            if projection.distanceToPolyline <= 150 {
                return max(0, totalRouteDistance - projection.distanceFromStart)
            }
        }

        let remainingSteps = steps.suffix(from: currentIndex)
        let distanceFromSteps = remainingSteps.reduce(0.0) { partial, step in
            partial + max(0, Double(step.distanceMeters))
        }

        if let location = pendingLocation, let destination {
            let directDistance = location.distance(
                from: CLLocation(latitude: destination.latitude, longitude: destination.longitude)
            )
            return max(distanceFromSteps, directDistance)
        }

        return distanceFromSteps
    }

    private func estimateRemainingTime(
        remainingDistance: CLLocationDistance,
        currentSpeed: CLLocationSpeed,
        currentIndex: Int
    ) -> TimeInterval {
        let remainingDurationFromSteps = steps
            .suffix(from: currentIndex)
            .reduce(0.0) { partial, step in partial + max(0, Double(step.durationSeconds)) }

        let routeDistance = max(plannedRouteDistanceMeters, cumulativeRouteDistance.last ?? 0)
        let distanceRatio = routeDistance > 0
            ? min(1, max(0, remainingDistance / routeDistance))
            : 1
        let plannedRemaining = plannedRouteDurationSeconds * distanceRatio
        let durationBaseline = max(remainingDurationFromSteps, plannedRemaining)

        guard currentSpeed > 0.8 else { return durationBaseline }
        let speedEstimate = remainingDistance / currentSpeed
        return max(durationBaseline * 0.65, speedEstimate)
    }

    private func remainingShadePercentage(from currentIndex: Int) -> Double {
        guard shadeTelemetryAvailable else { return 0.5 }
        let remainingSteps = steps.suffix(from: currentIndex)
        guard !remainingSteps.isEmpty else { return 0 }

        let weightedShade = remainingSteps.reduce(0.0) { partial, step in
            partial + shadeValue(for: step) * max(1, Double(step.distanceMeters))
        }
        let totalDistance = remainingSteps.reduce(0.0) { partial, step in
            partial + max(1, Double(step.distanceMeters))
        }

        guard totalDistance > 0 else { return 0 }
        return min(1, max(0, weightedShade / totalDistance))
    }

    private func shadeValue(for step: RouteStep) -> Double {
        guard shadeTelemetryAvailable else { return 0.5 }
        if let rawShade = step.segmentScores["shade"] {
            let normalized = rawShade > 1 ? rawShade / 100 : rawShade
            return min(1, max(0, normalized))
        }
        return step.isShaded ? 1.0 : 0.0
    }

    private func maybeEmitShadeWarning(progress: RouteProgress) {
        guard travelMode == .walking,
              shadeTelemetryAvailable,
              progress.distanceToNextTurn <= 30,
              let nextStep = progress.nextStep else { return }

        let currentShade = shadeValue(for: progress.currentStep)
        let nextShade = shadeValue(for: nextStep)
        guard currentShade >= 0.6, nextShade < 0.4 else { return }

        let alertId = "shade-warning-\(progress.currentStep.id.uuidString)"
        guard lastSyntheticAlertId != alertId else { return }
        lastSyntheticAlertId = alertId

        let warning = NavComfortAlert(
            alertId: alertId,
            type: .shadeGap,
            severity: .warning,
            message: "Entering direct sunlight in \(Int(progress.distanceToNextTurn.rounded())) m",
            segmentIdsAffected: [progress.currentStep.id.uuidString],
            suggestedAction: nil,
            createdAt: Date()
        )

        mergeAlerts(baseAlerts: client.activeAlerts, syntheticAlert: warning)
    }

    private func mergeAlerts(baseAlerts: [NavComfortAlert], syntheticAlert: NavComfortAlert? = nil) {
        var merged = baseAlerts
        if let syntheticAlert, !merged.contains(where: { $0.alertId == syntheticAlert.alertId }) {
            merged.insert(syntheticAlert, at: 0)
        } else if let syntheticId = lastSyntheticAlertId,
                  let currentSynthetic = activeAlerts.first(where: { $0.alertId == syntheticId }),
                  !merged.contains(where: { $0.alertId == syntheticId }) {
            merged.insert(currentSynthetic, at: 0)
        }
        activeAlerts = merged
    }

    /// Mirrors backend.nav_session_manager._fix_trustworthy: a GPS fix is only
    /// trusted to drive a threshold-based decision (here, step advancement) if
    /// its own accuracy radius doesn't exceed the distance threshold being
    /// evaluated — otherwise the true position could plausibly be on either
    /// side of that threshold, and acting on it risks a false advance from
    /// GPS noise alone (routine in the dense, building-shaded urban
    /// environments this app targets).
    ///
    /// Deliberate divergence from the backend: the backend treats missing/
    /// `None` accuracy as trustworthy (a backward-compat allowance for old
    /// clients that never reported accuracy at all). On iOS, a negative
    /// `horizontalAccuracy` means "invalid fix" per Apple's documented
    /// CLLocation semantics — a materially worse signal than "just not
    /// reported" — so this version treats negative accuracy as NOT
    /// trustworthy.
    private func isFixTrustworthy(_ location: CLLocation, thresholdM: Double) -> Bool {
        guard location.horizontalAccuracy >= 0 else { return false }
        return location.horizontalAccuracy <= thresholdM
    }

    private func advanceLocalStepIfNeeded(_ location: CLLocation) {
        guard !steps.isEmpty, fallbackStepIndex < steps.count else { return }
        // Polyline-projection based advancement: advance when projected position has passed
        // the current step's end arc-distance along the route.
        if !routePolyline.isEmpty, fallbackStepIndex < stepEndDistanceFromStart.count {
            // Off-route guard: if projection is >60m off the line, do not advance.
            // Gate on the fix's own accuracy against that same 60m threshold first —
            // an untrustworthy fix shouldn't drive this decision either way.
            guard isFixTrustworthy(location, thresholdM: 60) else { return }
            let proj = projectOntoPolyline(location)
            guard proj.distanceToPolyline < 60 else { return }
            while fallbackStepIndex < steps.count - 1
                && proj.distanceFromStart >= stepEndDistanceFromStart[fallbackStepIndex] - 5 {
                fallbackStepIndex += 1
            }
            return
        }
        // Fallback to legacy radius check if polyline isn't ready.
        guard isFixTrustworthy(location, thresholdM: 20) else { return }
        let currentStepLocation = CLLocation(
            latitude: steps[fallbackStepIndex].coordinate.latitude,
            longitude: steps[fallbackStepIndex].coordinate.longitude
        )
        if location.distance(from: currentStepLocation) < 20, fallbackStepIndex < steps.count - 1 {
            fallbackStepIndex += 1
        }
    }

    // MARK: - Reconnect

    private func scheduleReconnect() {
        guard reconnectTask == nil, let currentSessionId else { return }

        let delay = min(maxReconnectDelay, pow(2.0, Double(reconnectAttempts)))
        reconnectAttempts += 1

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            await MainActor.run {
                guard let self else { return }
                self.reconnectTask = nil
                guard self.state != .idle, self.state != .arrived else { return }
                Task {
                    await self.client.connect(sessionId: currentSessionId)
                }
            }
        }
    }

    private func buildLookahead(from currentIndex: Int) -> [RouteStep] {
        let start = currentIndex + 1
        guard start < steps.count else { return [] }
        let end = min(start + 3, steps.count)
        return Array(steps[start..<end])
    }

    private func buildElevationProfile(from currentIndex: Int) -> [Int] {
        let remainingSteps = steps.suffix(from: currentIndex)
        guard !remainingSteps.isEmpty else { return [] }

        // Use per-step gain if populated; otherwise distribute route total proportionally
        let hasPerStepData = remainingSteps.contains { $0.elevationGainFt > 0 }
        if hasPerStepData {
            return remainingSteps.map { $0.elevationGainFt }
        }

        guard routeElevationGainFt > 0 else { return Array(repeating: 0, count: remainingSteps.count) }

        let totalDist = remainingSteps.reduce(0.0) { $0 + max(1, Double($1.distanceMeters)) }
        return remainingSteps.map { step in
            let fraction = Double(step.distanceMeters) / totalDist
            return Int((Double(routeElevationGainFt) * fraction).rounded())
        }
    }

    // MARK: - Segment builders

    private func buildSegments(from steps: [RouteStep]) -> [NavSegmentScore] {
        steps.enumerated().map { index, step in
            let coords = step.polylineCoords.isEmpty ? [step.coordinate] : step.polylineCoords
            let scores = shadeTelemetryAvailable
                ? step.segmentScores
                : step.segmentScores.filter { $0.key != "shade" }
            let dominantScore = scores.max { lhs, rhs in
                normalizedScore(lhs.value) < normalizedScore(rhs.value)
            }?.key ?? "safety"

            return NavSegmentScore(
                segmentId: "step-\(index)-\(step.id.uuidString)",
                distanceM: Double(max(1, step.distanceMeters)),
                durationS: Double(max(1, step.durationSeconds)),
                scores: scores,
                dominantScore: dominantScore,
                geometry: coords.map { NavLatLng(lat: $0.latitude, lng: $0.longitude) },
                instruction: step.instruction
            )
        }
    }

    private func buildShadeSegments(from steps: [RouteStep]) -> [ShadeSegment] {
        guard shadeTelemetryAvailable else { return [] }
        return steps.flatMap { step in
            let coords = step.polylineCoords
            guard coords.count >= 2 else { return [ShadeSegment]() }
            let level = shadeValue(for: step)
            return zip(coords, coords.dropFirst()).map { start, end in
                ShadeSegment(
                    start: start,
                    end: end,
                    shadeLevel: level,
                    shadeSource: level >= 0.7 ? .tree : (level >= 0.3 ? .awning : .none),
                    validUntil: Date().addingTimeInterval(600)
                )
            }
        }
    }

    private func normalizedScore(_ value: Double) -> Double {
        let normalized = value > 1 ? value / 100 : value
        return min(1, max(0, normalized))
    }
}
