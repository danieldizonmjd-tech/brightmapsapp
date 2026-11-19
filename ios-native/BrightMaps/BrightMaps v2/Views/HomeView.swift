import SwiftUI
import CoreLocation

// MARK: - HomeView
struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var preferences: UserPreferences
    @ObservedObject private var purchaseManager = PurchaseManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @StateObject private var tooltipCoordinator = TooltipCoordinator()
    @State private var tooltipFrames: [TooltipStep: CGRect] = [:]
    @State private var showErrorToast = false
    @State private var routePolylines: [RoutePolyline] = []
    @State private var markers: [BrightMarker] = []
    private static let pinnedMarkerID = UUID()
    @State private var paywallCoordinator = PaywallCoordinator.shared
    @State private var mapBearing: Double = 0
    @State private var showRouteLabels: Bool = false
    @State private var routeColorScheme: RouteColorScheme = .comfort
    @State private var showForecast = false
    @State private var showProfile = false
    @State private var showHistory = false
    @State private var selectedRestStopDetail: RestStopRouteStop? = nil
    @State private var layerPanelExpanded: Bool = false
    @State private var routePolylineSignature: String = ""
    @State private var droppedPinAnimationToken: UUID?
    @State private var layerFetchTask: Task<Void, Never>? = nil
    @State private var lastFetchedLayerBounds: MapBounds? = nil
    @State private var lastFetchedLayerZoomBucket: Int? = nil
    @State private var hasCenteredInitialLocation = false
    private let layerBoundsGrid = 0.005

    private var hasProAccess: Bool {
        purchaseManager.isPro || TierManager.shared.isPaid
    }

    /// Which tour phase belongs to the given screen, so a phase's coach marks
    /// only render on the screen they describe.
    private func tooltipPhase(for screen: ScreenState) -> TooltipPhase? {
        switch screen {
        case .home: return .initialLoad
        case .routePreview: return .routePlanning
        case .activeNavigation: return .liveNav
        default: return nil
        }
    }

    private var shouldShowTooltip: Bool {
        guard tooltipCoordinator.isActive, let step = tooltipCoordinator.currentStep else { return false }
        return step.phase == tooltipPhase(for: appState.screenState)
    }

    var body: some View {
        ZStack {
            // Full-screen map
            mapContent

            // Location denied banner
            if locationManager.shouldShowSettingsPrompt {
                VStack {
                    LocationDeniedBanner()
                    Spacer()
                }
                .padding(.top, 60)
            }

            // Top-left: Weather widget + right-side controls (hidden during active navigation)
            if appState.screenState != .activeNavigation {
                topMapControls
            } // end: hide controls during activeNavigation
            if appState.screenState != .search && appState.screenState != .activeNavigation && !appState.isPinpointDestinationSelecting {
                bottomSheetOverlay
            }

            if appState.screenState != .search && appState.screenState != .activeNavigation && !appState.isPinpointDestinationSelecting {
                trialBannerOverlay
                    .zIndex(15)
            }

            // Pinned destination shade preview (long-press on map)
            if appState.pinnedCoordinate != nil,
               appState.screenState == .home || appState.screenState == .search {
                VStack {
                    Spacer()
                    PinnedDestinationCard()
                        .padding(.bottom, Spacing.xxl + Spacing.xl)
                }
                .zIndex(18)
            }

            // Active navigation overlay
            if appState.screenState == .activeNavigation {
                ActiveNavigationView()
                    .transition(.opacity)
            }

            // Search overlay
            if appState.screenState == .search {
                SearchOverlayView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }

            if appState.isPinpointDestinationSelecting {
                PinpointDestinationOverlay(
                    coordinate: appState.cameraPosition.coordinate,
                    onCancel: { appState.cancelPinpointDestinationSelection() },
                    onConfirm: {
                        playPinDropAnimation()
                        appState.routeToPinpointDestination()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(22)
            }

            if let droppedPinAnimationToken {
                ConfirmedPinDropView()
                    .id(droppedPinAnimationToken)
                    .allowsHitTesting(false)
                    .zIndex(23)
            }

            // Error toast
            if let error = appState.errorMessage {
                VStack {
                    ErrorToast(message: error)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                }
                .padding(.top, 54)
                .zIndex(20)
            }

            #if DEBUG
            APIUsageDebugOverlay()
                .zIndex(30)
            #endif

            if shouldShowTooltip, let step = tooltipCoordinator.currentStep {
                TooltipOverlayView(
                    step: step,
                    targetFrame: tooltipFrames[step] ?? .zero,
                    stepIndex: tooltipCoordinator.stepIndex,
                    stepCount: tooltipCoordinator.stepCount,
                    isLast: tooltipCoordinator.isLastInPhase,
                    onSkip: { tooltipCoordinator.endTour(preferences: preferences) },
                    onNext: { tooltipCoordinator.advance(preferences: preferences) }
                )
                .transition(.opacity)
                .zIndex(60)
            }
        }
        .onPreferenceChange(TooltipFramesKey.self) { frames in
            guard frames != tooltipFrames else { return }
            // Preference values are produced during layout. Defer the state
            // write to the next run-loop turn so it cannot invalidate the same
            // layout pass that is still reducing TooltipFramesKey.
            DispatchQueue.main.async {
                if frames != tooltipFrames {
                    tooltipFrames = frames
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: appState.errorMessage)
        .onAppear {
            locationManager.requestLocationPermission()
            locationManager.startUpdatingLocation()
            if let loc = locationManager.userLocation {
                centerInitialMapIfNeeded(on: loc)
                // Only fetch weather here if we already have a real GPS fix.
                // Falling back to the map's camera position (a previously
                // viewed city, a route preview, whatever was last on screen)
                // used to seed the weather dedup cache with the wrong
                // location — if that camera position happened to be within
                // the 1km/15min dedup window of the real location once GPS
                // caught up, the correction fetch below would be silently
                // skipped and the app would keep showing weather for
                // wherever the camera used to be pointed, not the user.
                appState.fetchWeather(lat: loc.coordinate.latitude, lng: loc.coordinate.longitude)
            }
            tooltipCoordinator.enterPhase(.initialLoad, preferences: preferences, delay: 1.4)
        }
        .onChange(of: locationManager.userLocation) { old, loc in
            updatePolylineAndMarkers()
            if let loc = loc {
                if old == nil { centerInitialMapIfNeeded(on: loc) }
                appState.updateUserLocation(loc)  // keep AppState in sync
                appState.fetchWeather(lat: loc.coordinate.latitude, lng: loc.coordinate.longitude)
                appState.refreshActiveExploreModeIfNeeded()
            }
        }
        .onChange(of: appState.selectedRoute) { _, _ in updateRoutePolylines() }
        .onChange(of: appState.availableRoutes) { _, _ in updateRoutePolylines() }
        .onChange(of: appState.routePolylineRefreshNonce) { _, _ in
            routePolylineSignature = ""
            updateRoutePolylines()
        }
        .onChange(of: appState.travelMode) { _, newMode in
            handleTravelModeChange(newMode)
        }
        .onChange(of: appState.bikingEnabled) { _, enabled in
            appState.layerBikeData = nil
        }
        .onChange(of: appState.screenState) { _, newState in
            handleScreenStateChange(newState)
            if let phase = tooltipPhase(for: newState) {
                tooltipCoordinator.enterPhase(phase, preferences: preferences)
            }
        }
        .onChange(of: appState.selectedDestination) { _, dest in
            updateMarkers(for: dest)
        }
        .onChange(of: appState.searchResults) { _, _ in
            updateMarkers(for: appState.selectedDestination)
        }
        .onChange(of: appState.pinnedCoordinate) { _, _ in
            updateMarkers(for: appState.selectedDestination)
        }
        .onReceive(NotificationCenter.default.publisher(for: .brightMapsShowPaywall)) { _ in
            paywallCoordinator.present()
        }
        .onReceive(NotificationCenter.default.publisher(for: .brightMapsReplayTooltipTour)) { _ in
            tooltipCoordinator.replay(preferences: preferences)
        }
        .onChange(of: appState.showUpgradePaywall) { _, shouldShow in
            if shouldShow {
                paywallCoordinator.present()
                appState.showUpgradePaywall = false
            }
        }
        .sheet(item: $appState.activeSheet) { sheet in
            sheetView(for: sheet)
        }
        .sheet(isPresented: $showForecast) {
            WalkingForecastView().environmentObject(appState)
                .presentationDetents([FeatureGate.walkingForecast ? .large : .medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showProfile) {
            ProfileView()
                .environmentObject(appState)
        }
        .sheet(isPresented: $showHistory) {
            JourneyHistoryTab()
                .environmentObject(appState)
        }
        .sheet(item: $selectedRestStopDetail) { stop in
            RestStopDetailCard(
                stop: stop,
                onRemove: {
                    selectedRestStopDetail = nil
                    appState.removeRestStop(stop)
                }
            )
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: paywallBinding) {
            ProPaywallView()
        }
    }

    private var mapContent: some View {
        BrightMapsMapView(
            cameraPosition: $appState.cameraPosition,
            routePolylines: $routePolylines,
            fitBoundsRequest: $appState.fitBoundsRequest,
            mapStyleJSON: $appState.mapStyleJSON,
            markers: $markers,
            shadeLayerData: $appState.layerShadeData,
            crimeLayerData: $appState.layerCrimeData,
            bikeLayerData: $appState.layerBikeData,
            aqiLayerData: $appState.layerAQIData,
            restStopLayerData: $appState.layerRestStopData,
            amenitiesLayerData: $appState.layerAmenitiesData,
            mapLayerData: $appState.mapLayerData,
            selectedMapLayerFeatureID: $appState.selectedExploreFeatureID,
            comfortCanvasData: $appState.comfortCanvasData,
            trafficEnabled: $appState.trafficEnabled,
            transitEnabled: $appState.transitEnabled,
            bikingEnabled: $appState.bikingEnabled,
            mapViewMode: $appState.mapViewMode,
            travelMode: $appState.travelMode,
            showRouteLabels: $showRouteLabels,
            routeRevealStage: appState.routeRevealStage,
            routeLineDisplayMode: appState.routeLineDisplayMode,
            navigationCurrentSegmentIndex: appState.currentStepIndex,
            navigationShadeSegments: appState.navigationShadeSegments,
            navigationTurnPreviewCoords: appState.navigationTurnPreviewCoords,
            navigationRerouting: appState.navigationRerouting,
            isNavigationActive: appState.screenState == .activeNavigation,
            currentUserLocation: locationManager.userLocation,
            currentHeadingDegrees: liveMapHeadingDegrees,
            currentSpeedMPH: liveMapSpeedMPH,
            navigationComfortScore: liveMapComfortScore,
            navigationRemainingMinutes: appState.navigationRemainingMinutes,
            navigationRemainingDistanceMiles: appState.navigationRemainingDistanceMiles,
            isPinpointDestinationSelecting: appState.isPinpointDestinationSelecting,
            onMapTap: handleMapTap,
            onMapLongPress: handleMapLongPress,
            onMarkerTap: handleMarkerTap,
            onRestStopTap: handleRestStopTap,
            onPOITap: handlePOITap,
            onPolylineTap: handleRouteTap,
            onRegionChanged: { bounds in
                scheduleLayerFetch(bounds: bounds)
            },
            onUserGestureStart: handleMapGestureStart
        )
        .ignoresSafeArea()
    }

    private func handleRestStopTap(_ id: String) {
        guard let stop = appState.restStopResponse?.foundStops.first(where: { $0.id == id }) else { return }
        selectedRestStopDetail = stop
    }

    @MainActor
    private func scheduleLayerFetch(bounds: MapBounds) {
        let quantized = quantizedLayerBounds(bounds)
        let zoomBucket = Int((appState.cameraPosition.zoom * 10).rounded())
        guard !shouldSkipLayerFetch(bounds: quantized, zoomBucket: zoomBucket) else { return }

        layerFetchTask?.cancel()
        layerFetchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            guard !shouldSkipLayerFetch(bounds: quantized, zoomBucket: zoomBucket) else { return }

            lastFetchedLayerBounds = quantized
            lastFetchedLayerZoomBucket = zoomBucket
            fetchMapLayers(for: quantized)
        }
    }

    private func fetchMapLayers(for bounds: MapBounds) {
        if appState.activeMapLayers.contains(BrightMapsTheme.LayerID.comfort) {
            appState.fetchComfortCanvasIfNeeded(bounds: bounds)
        } else {
            appState.comfortCanvasData = nil
        }

        for layerID in appState.activeMapLayers.sorted()
            where MapLayerType(rawValue: layerID)?.isV1Layer == true {
            appState.fetchLayerData(
                layer: layerID,
                bounds: (bounds.south, bounds.west, bounds.north, bounds.east)
            )
        }
    }

    private func quantizedLayerBounds(_ bounds: MapBounds) -> MapBounds {
        func down(_ value: Double) -> Double {
            (value / layerBoundsGrid).rounded(.down) * layerBoundsGrid
        }
        func up(_ value: Double) -> Double {
            (value / layerBoundsGrid).rounded(.up) * layerBoundsGrid
        }
        return MapBounds(
            south: down(bounds.south),
            west: down(bounds.west),
            north: up(bounds.north),
            east: up(bounds.east)
        )
    }

    private func shouldSkipLayerFetch(bounds: MapBounds, zoomBucket: Int) -> Bool {
        guard let lastBounds = lastFetchedLayerBounds,
              lastFetchedLayerZoomBucket == zoomBucket else { return false }
        return overlapRatio(lastBounds, bounds) > 0.75
    }

    private func overlapRatio(_ existing: MapBounds, _ candidate: MapBounds) -> Double {
        let west = max(existing.west, candidate.west)
        let east = min(existing.east, candidate.east)
        let south = max(existing.south, candidate.south)
        let north = min(existing.north, candidate.north)
        guard east > west, north > south else { return 0 }
        let overlap = (east - west) * (north - south)
        let candidateArea = max(0.000001, (candidate.east - candidate.west) * (candidate.north - candidate.south))
        return overlap / candidateArea
    }

    private var liveMapHeadingDegrees: Double {
        if let heading = locationManager.heading?.trueHeading, heading >= 0 {
            return heading
        }
        if let course = locationManager.userLocation?.course, course >= 0 {
            return course
        }
        return appState.cameraPosition.bearing
    }

    private var liveMapSpeedMPH: Double {
        max(0, (locationManager.userLocation?.speed ?? 0) * 2.23694)
    }

    private var liveMapComfortScore: Int {
        let score = appState.selectedRoute?.comfortScore.total ?? 65
        return Int(min(100, max(0, score)).rounded())
    }

    // MARK: - Sheet content routing
    private var requestedBottomSheetDetent: BottomSheetView<AnyView>.SheetDetent? {
        switch appState.screenState {
        case .routePreview, .placeDetail:
            return .expanded
        default:
            return nil
        }
    }

    private var bottomSheetBackgroundColor: Color {
        // Home sheet is white in light mode, near-black green in dark mode.
        appState.screenState == .home ? Color.adaptive(light: "#FFFFFF", dark: "#06120C") : .sheetBackground
    }

    private var bottomSheetOverlay: some View {
        GeometryReader { geo in
            VStack {
                Spacer()
                BottomSheetView(
                    content: {
                    bottomSheetContent
                    },
                    requestedDetent: requestedBottomSheetDetent,
                    backgroundColor: bottomSheetBackgroundColor,
                    usesBrandGlass: false
                )
                .frame(height: geo.size.height)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.opacity)
    }

    private var topMapControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                HStack(alignment: .top) {
                    mapLogoBadge
                    Spacer()
                    rightMapControls
                }

                weatherOrRouteLineControl
                    .fixedSize(horizontal: true, vertical: false)
                    .tooltipTarget(isShowingRouteLineControl ? .routeLineMode : .weatherConditions)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 1)
            }
            .padding(.top, Spacing.sm)
            .padding(.horizontal, Spacing.md)

            Spacer()
        }
    }

    /// Occupies the weather widget's spot at the top of the map while route
    /// cards are on screen (route planning / active navigation), since the
    /// route-line mode toggle + legend is only relevant then. Reverts to the
    /// weather widget the rest of the time — one slot, not two competing
    /// overlays.
    private var isShowingRouteLineControl: Bool {
        (appState.screenState == .routePreview || appState.screenState == .activeNavigation)
            && FeatureGate.isEnabled(.shadeRouting)
    }

    @ViewBuilder
    private var weatherOrRouteLineControl: some View {
        if isShowingRouteLineControl {
            routeLineModeControl
        } else {
            weatherWidget
        }
    }

    /// Compact enough to sit in the weather widget's slot without overflowing:
    /// the legend lays out in a fixed 2-column grid (label below the mode
    /// toggle) instead of a single scrolling row, so labels like "Building
    /// shade" render in full rather than clipping. The mode row is pinned to
    /// the same 200pt width as the legend so both rows read as one card
    /// rather than a narrow pill stacked on a wide grid.
    ///
    /// Chrome (canopy-green card, rounded corners, hairline stroke, soft
    /// shadow) deliberately mirrors `WeatherWidget` — the two views swap
    /// into the exact same screen slot, so they should read as one widget
    /// family with different content, not two unrelated looks. Active-mode
    /// amber matches this codebase's existing amber-signals-Pro convention
    /// (this control only ever shows for Pro users — see
    /// `isShowingRouteLineControl`'s `shadeRouting` gate).
    private var routeLineModeControl: some View {
        VStack(spacing: 7) {
            HStack(spacing: 3) {
                ForEach(RouteLineDisplayMode.allCases) { mode in
                    let isActive = appState.routeLineDisplayMode == mode
                    Button {
                        guard !isActive else { return }
                        withAnimation(.spring(duration: 0.25)) {
                            appState.routeLineDisplayMode = mode
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(mode.displayName)
                                .font(.brightNano.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(isActive ? Color.brightMapsForest : Color.electricGreen.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(isActive ? Color.brightMapsAmber : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .accessibilityLabel("\(mode.displayName) route coloring")
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(width: 200)

            LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                alignment: .leading,
                spacing: 4
            ) {
                ForEach(appState.routeLineDisplayMode.legendEntries, id: \.label) { entry in
                    HStack(spacing: 4) {
                        Circle().fill(entry.color).frame(width: 7, height: 7)
                        Text(entry.label)
                            .font(.brightTiny.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
            .frame(width: 200)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.canopyGreen, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
    }

    private var paywallBinding: Binding<Bool> {
        Binding(
            get: { paywallCoordinator.isPresented },
            set: { paywallCoordinator.isPresented = $0 }
        )
    }

    private var trialBannerOverlay: some View {
        VStack {
            if TrialManager.shared.isTrialExpired {
                TrialExpiryBanner {
                    paywallCoordinator.present()
                }
            } else {
                TrialStatusBanner {
                    paywallCoordinator.present()
                }
            }
            Spacer()
        }
        .padding(.top, 92)
        .allowsHitTesting(true)
    }

    private var rightMapControls: some View {
        VStack(spacing: 8) {
            profileButton
                .tooltipTarget(.profile)
            if appState.isSignedIn && !hasProAccess {
                upgradeButton
            }
            settingsButton
            MapControlButton(
                systemImage: "location.fill",
                action: { locateUser() },
                isLocating: locationManager.userLocation == nil
            )

            if appState.screenState == .home || appState.screenState == .routePreview {
                MapLayerToggleView(
                    isExpanded: $layerPanelExpanded,
                    mapViewMode: $appState.mapViewMode,
                    trafficEnabled: $appState.trafficEnabled,
                    transitEnabled: $appState.transitEnabled,
                    bikingEnabled: $appState.bikingEnabled,
                    mapBounds: mapBounds
                )
                .zIndex(layerPanelExpanded ? 100 : 0)
                .tooltipTarget(.mapLayers)
                MapControlButton(
                    systemImage: "location.north.line.fill",
                    action: { resetCameraNorth() },
                    compassBearing: mapBearing
                )
            }
        }
    }

    private var upgradeButton: some View {
        Button { paywallCoordinator.present() } label: {
            ZStack {
                Circle()
                    .fill(Color.cardBackground.opacity(0.96))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Circle()
                            .stroke(Color(red: 0.49, green: 0.28, blue: 0.88).opacity(0.35), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
                PurpleUpgradeStar(size: 20)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Upgrade to BrightMaps Pro")
    }

    private var settingsButton: some View {
        Button {
            appState.activeSheet = .settings
        } label: {
            ZStack {
                Circle()
                    .fill(Color.cardBackground)
                    .frame(width: 44, height: 44)
                    .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.forestGreen)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
    }

    private var profileButton: some View {
        Group {
            if appState.isSignedIn || hasProAccess {
                Button { showProfile = true } label: {
                    ZStack {
                        Circle()
                            .fill(Color.cardBackground)
                            .frame(width: 44, height: 44)
                            .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 3)
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.forestGreen)
                    }
                }
                .buttonStyle(.plain)
            } else {
                upgradeButton
            }
        }
    }

    private func handleTravelModeChange(_ newMode: TravelMode) {
        appState.trafficEnabled = false
        updateRoutePolylines()
    }

    private func handleScreenStateChange(_ newState: ScreenState) {
        showRouteLabels = newState == .routePreview
        guard newState != .search else { return }
        updateRoutePolylines()
        updateMarkers(for: appState.selectedDestination)
    }

    @ViewBuilder
    private func sheetView(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .settings:
            SettingsView()
        case .placeDetail:
            if let place = appState.selectedDestination {
                PlaceDetailView(place: place)
                    .presentationDetents([.medium, .large])
            }
        case .arrival:
            if let dest = appState.selectedDestination {
                ArrivalView(destination: dest)
                    .presentationDetents([.medium])
                    .interactiveDismissDisabled()
            }
        }
    }

    private var bottomSheetContent: AnyView {
        switch appState.screenState {
        case .home:
            return AnyView(HomeSheetContentView())
        case .routePreview:
            return AnyView(RoutePreviewView())
        case .placeDetail:
            if let place = appState.selectedDestination {
                return AnyView(PlaceDetailView(place: place))
            }
            return AnyView(HomeSheetContentView())
        default:
            return AnyView(HomeSheetContentView())
        }
    }

    // MARK: - Weather widget
    private var weatherWidget: some View {
        WeatherWidget(weather: appState.weatherData) {
            showForecast = true
        }
    }

    private var mapLogoBadge: some View {
        BrightMapsLogoMark(size: 48, glow: false)
            #if DEBUG
            .onLongPressGesture {
                APIUsageDebugOverlayController.shared.toggle()
            }
            #endif
    }

    // MARK: - Helpers
    private var mapBounds: (south: Double, west: Double, north: Double, east: Double) {
        let lat = appState.cameraPosition.latitude
        let lng = appState.cameraPosition.longitude
        let delta = 0.015  // ~1.5km radius
        return (lat - delta, lng - delta * 1.5, lat + delta, lng + delta * 1.5)
    }

    private func handleMarkerTap(_ marker: BrightMarker) {
        // Look in all known place lists first
        let allKnown = appState.searchResults + appState.nearbyPlaces
        if let place = allKnown.first(where: { $0.id == marker.id || $0.name == marker.title }) {
            appState.selectedDestination = place
            withAnimation { appState.screenState = .placeDetail }
        } else {
            // Synthesize a Place from the marker data (e.g. a nearby/search result marker)
            let place = Place(
                id: UUID(),
                placeId: nil,
                name: marker.title,
                address: "",
                coordinate: marker.coordinate,
                category: marker.category,
                rating: 0,
                distance: 0,
                isOpen: nil,
                hours: "",
                description: ""
            )
            appState.selectedDestination = place
            withAnimation { appState.screenState = .placeDetail }
        }
    }

    private func handleMapTap(_ coordinate: CLLocationCoordinate2D) {
        guard !appState.isPinpointDestinationSelecting else { return }
        guard appState.screenState == .activeNavigation else { return }
        _ = coordinate
        appState.navigationFreeLook = true
        appState.navigationOverviewMode = false
    }

    private func handleMapLongPress(_ coordinate: CLLocationCoordinate2D) {
        guard !appState.isPinpointDestinationSelecting else { return }
        guard appState.screenState == .home || appState.screenState == .search else { return }
        appState.loadPinnedDestinationPreview(at: coordinate)
    }

    private func handlePOITap(_ placeId: String, _ name: String, _ location: CLLocationCoordinate2D) {
        let stub = Place(
            id: UUID(),
            placeId: placeId,
            name: name,
            address: "",
            coordinate: location,
            category: "place",
            rating: 0,
            distance: 0,
            isOpen: nil,
            hours: "",
            description: ""
        )
        appState.selectedDestination = stub
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            appState.screenState = .placeDetail
        }
        Task {
            if let detailed = try? await BrightMapsAPI.fetchPlaceDetail(placeId: placeId) {
                await MainActor.run {
                    appState.selectedDestination = detailed
                }
            }
        }
    }

    private func handleRouteTap(_ routeId: UUID) {
        guard let route = appState.availableRoutes.first(where: { $0.id == routeId }) else { return }
        appState.selectRoute(route)
        if appState.screenState != .activeNavigation, !route.polylineCoords.isEmpty {
            appState.fitBoundsRequest = FitBoundsRequest(
                nonce: UUID(),
                coordinates: route.polylineCoords,
                paddingPts: 80
            )
        }
    }

    private func handleMapGestureStart() {
        guard appState.screenState == .activeNavigation else { return }
        appState.navigationFreeLook = true
        appState.navigationOverviewMode = false
    }

    private func locateUser() {
        guard let loc = locationManager.userLocation else {
            locationManager.startUpdatingLocation()
            return
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            appState.cameraPosition = CameraPosition(
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                zoom: 16,
                bearing: locationManager.heading?.trueHeading ?? 0,
                viewingAngle: 0
            )
        }
    }

    private func centerInitialMapIfNeeded(on location: CLLocation) {
        guard !hasCenteredInitialLocation else { return }
        hasCenteredInitialLocation = true
        appState.updateUserLocation(location)

        let currentCenter = CLLocation(
            latitude: appState.cameraPosition.latitude,
            longitude: appState.cameraPosition.longitude
        )
        guard currentCenter.distance(from: location) > 25 else { return }
        appState.cameraPosition = CameraPosition(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            zoom: 16,
            bearing: 0,
            viewingAngle: 0
        )
    }

    private func resetCameraNorth() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            appState.cameraPosition.bearing = 0
            appState.cameraPosition.viewingAngle = 0
            mapBearing = 0
        }
    }

    private func updatePolylineAndMarkers() {}

    private func updateRoutePolylines() {
        // Show all available routes both in routePreview AND activeNavigation (so user can tap alternates mid-nav)
        let showExploreRoutes = appState.mapMode == .explore
            && appState.exploreMode == .roundTrip
            && !appState.availableRoutes.isEmpty
        let showAllRoutes = (appState.screenState == .routePreview || appState.screenState == .activeNavigation || showExploreRoutes)
            && !appState.availableRoutes.isEmpty
        let nextSignature = mapRouteSignature(showAllRoutes: showAllRoutes)
        #if DEBUG
        print("[ShadeDebug] updateRoutePolylines called showAllRoutes=\(showAllRoutes) signatureChanged=\(nextSignature != routePolylineSignature) availableRoutesSegCounts=\(appState.availableRoutes.map(\.shadeSegments.count)) selectedRouteSegCount=\(appState.selectedRoute?.shadeSegments.count ?? -1)")
        #endif
        guard nextSignature != routePolylineSignature else { return }
        routePolylineSignature = nextSignature

        if showAllRoutes {
            routePolylines = appState.availableRoutes.map { route in
                let displayRoute = route.id == appState.selectedRoute?.id
                    ? (appState.selectedRoute ?? route)
                    : route
                let canShowShade = FeatureGate.isEnabled(.shadeRouting)
                return RoutePolyline(
                    id: displayRoute.id,
                    coords: displayRoute.polylineCoords,
                    color: displayRoute.type.accentColor,
                    strokeWidth: displayRoute.id == appState.selectedRoute?.id ? 6 : 3.5,
                    isSelected: displayRoute.id == appState.selectedRoute?.id,
                    trafficLevel: displayRoute.trafficLevel,
                    transitLineColor: displayRoute.transitLines.first?.color,
                    durationMinutes: displayRoute.durationMinutes,
                    // Match the route card title exactly (cards use displayName) so the
                    // on-map label and the card never show different names for one route.
                    routeName: displayRoute.displayName(for: appState.travelMode, allowShadeFeatures: canShowShade),
                    // Use the same fallback chain the route card uses (avgShadePercent
                    // prefers shadeSummary.shadePercentage over the raw shadeScore field)
                    // so the map pin's "most shaded" comparison agrees with the card's —
                    // the two used different numbers before, which could disagree about
                    // which route is actually the most shaded.
                    shadeScore: canShowShade ? (displayRoute.avgShadePercent ?? displayRoute.shadeScore) : 0,
                    elevationGainFt: displayRoute.elevationGainFt,
                    isRecommended: displayRoute.isRecommended,
                    routeType: displayRoute.type,
                    stepSegments: displayRoute.stepSegments,
                    stepScores: displayRoute.steps.map(\.segmentScores),
                    shadeSegments: canShowShade ? displayRoute.shadeSegments : [],
                    shadeCertified: canShowShade && displayRoute.shadeCertified,
                    shadeSegmentColoringEnabled: canShowShade && (displayRoute.shadeSegmentColoringEnabled || !displayRoute.shadeSegments.isEmpty),
                    shadeDataTier: canShowShade ? displayRoute.shadeDataTier : "unsupported",
                    elevationProfile: displayRoute.elevationProfile,
                    turnMarkers: displayRoute.steps.significantTurnMarkers,
                    renderVersion: appState.routePolylineRefreshNonce,
                    // Free tier — traffic stress isn't gated by FeatureGate.
                    pathQuality: displayRoute.pathQuality
                )
            }
            // Fit map to the selected route in route preview and generated loop explore results.
            if appState.screenState == .routePreview || showExploreRoutes {
                let coords = appState.selectedRoute?.polylineCoords
                    ?? appState.availableRoutes.flatMap(\.polylineCoords)
                if !coords.isEmpty {
                    appState.fitBoundsRequest = FitBoundsRequest(
                        coordinates: coords,
                        paddingPts: 80
                    )
                }
            }
        } else if let route = appState.selectedRoute {
            let canShowShade = FeatureGate.isEnabled(.shadeRouting)
            routePolylines = [RoutePolyline(
                id: route.id,
                coords: route.polylineCoords,
                color: route.type.modeAccentColor(for: appState.travelMode),
                strokeWidth: 6,
                isSelected: true,
                trafficLevel: route.trafficLevel,
                transitLineColor: route.transitLines.first?.color,
                durationMinutes: route.durationMinutes,
                routeName: route.displayName(for: appState.travelMode, allowShadeFeatures: canShowShade),
                shadeScore: canShowShade ? (route.avgShadePercent ?? route.shadeScore) : 0,
                elevationGainFt: route.elevationGainFt,
                isRecommended: route.isRecommended,
                routeType: route.type,
                stepSegments: route.stepSegments,
                stepScores: route.steps.map(\.segmentScores),
                shadeSegments: canShowShade ? route.shadeSegments : [],
                shadeCertified: canShowShade && route.shadeCertified,
                shadeSegmentColoringEnabled: canShowShade && (route.shadeSegmentColoringEnabled || !route.shadeSegments.isEmpty),
                shadeDataTier: canShowShade ? route.shadeDataTier : "unsupported",
                elevationProfile: route.elevationProfile,
                turnMarkers: route.steps.significantTurnMarkers,
                renderVersion: appState.routePolylineRefreshNonce,
                // Free tier — traffic stress isn't gated by FeatureGate.
                pathQuality: route.pathQuality
            )]
        } else {
            routePolylines = []
        }
        #if DEBUG
        print("[ShadeDebug] updateRoutePolylines FINISHED routePolylinesSegCounts=\(routePolylines.map(\.shadeSegments.count)) isSelected=\(routePolylines.map(\.isSelected))")
        #endif
    }

    private func mapRouteSignature(showAllRoutes: Bool) -> String {
        let routes = showAllRoutes
            ? appState.availableRoutes.map { route in
                route.id == appState.selectedRoute?.id ? (appState.selectedRoute ?? route) : route
            }
            : appState.selectedRoute.map { [$0] } ?? []
        let routeBits = routes.map { route in
            [
                route.id.uuidString,
                route.id == appState.selectedRoute?.id ? "selected" : "preview",
                "\(route.durationMinutes)",
                String(format: "%.3f", route.distanceMiles),
                "\(route.elevationGainFt)",
                "\(Int(route.shadeScore.rounded()))",
                route.name ?? "",
                "\(route.polylineCoords.count)",
                "\(route.stepSegments.count)",
                "\(route.shadeSegments.count)",
                route.shadeDataTier,
                route.shadeCertified ? "cert" : "uncert"
            ].joined(separator: ":")
        }
        return [
            appState.screenState == .routePreview ? "preview" : appState.screenState == .activeNavigation ? "nav" : "none",
            appState.travelMode.rawValue,
            "\(appState.routePolylineRefreshNonce)",
            showAllRoutes ? "all" : "single",
            routeBits.joined(separator: "|")
        ].joined(separator: "#")
    }

    private func updateMarkers(for place: Place?) {
        if !appState.searchResults.isEmpty && place == nil {
            markers = appState.searchResults.map { result in
                BrightMarker(
                    id: result.id,
                    coordinate: result.coordinate,
                    title: result.name,
                    category: result.category,
                    color: PlaceCategoryIcon.color(for: result.category),
                    showsTitle: true
                )
            }
            return
        }

        guard let place else {
            markers = pinnedMarker.map { [$0] } ?? []
            return
        }
        markers = [
            BrightMarker(
                id: place.id,
                coordinate: place.coordinate,
                title: place.name,
                category: place.category,
                color: .forestGreen
            )
        ] + (pinnedMarker.map { [$0] } ?? [])
    }

    private var pinnedMarker: BrightMarker? {
        guard let coordinate = appState.pinnedCoordinate else { return nil }
        return BrightMarker(
            id: Self.pinnedMarkerID,
            coordinate: coordinate,
            title: "Pinned destination",
            category: "pin",
            color: .dangerRed
        )
    }

    private func playPinDropAnimation() {
        let token = UUID()
        droppedPinAnimationToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if droppedPinAnimationToken == token {
                droppedPinAnimationToken = nil
            }
        }
    }
}

// MARK: - Location Denied Banner
private struct LocationDeniedBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "location.slash.fill")
                .foregroundStyle(Color.dangerRed)
            Text("Location access denied.")
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
            Spacer()
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Settings")
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.dangerRed)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: ShadowToken.card.color, radius: 10, x: 0, y: 4)
        .padding(.horizontal, Spacing.md)
    }
}

// MARK: - Error Toast
private struct ErrorToast: View {
    var message: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.warningAmber)
            Text(message)
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .clipShape(Capsule())
        .shadow(color: ShadowToken.card.color, radius: 10, x: 0, y: 4)
        .padding(.horizontal, Spacing.xl)
    }
}

private struct PinpointDestinationOverlay: View {
    let coordinate: CLLocationCoordinate2D
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            VStack {
                HStack(spacing: 10) {
                    BrightMapsPinImage(size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pick a destination")
                            .font(.brightCaption.weight(.black))
                            .foregroundStyle(Color.labelPrimary)
                        Text("Pan and zoom until the crosshair is on your destination.")
                            .font(.brightMicro.weight(.semibold))
                            .foregroundStyle(Color.labelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .black))
                            .foregroundStyle(Color.labelSecondary)
                            .frame(width: 32, height: 32)
                            .background(Color.labelPrimary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.forestGreen.opacity(0.16), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.10), radius: 12, x: 0, y: 5)
                .padding(.horizontal, Spacing.md)
                .padding(.top, 86)

                Spacer()

                Button(action: onConfirm) {
                    HStack(spacing: 10) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.system(size: 14, weight: .black))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Route here")
                                .font(.brightCaption.weight(.black))
                            Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                                .font(.brightNano.weight(.semibold))
                                .monospacedDigit()
                        }
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 58)
                    .background(Color.forestGreen, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color.forestGreen.opacity(0.24), radius: 14, x: 0, y: 6)
                }
                .buttonStyle(ScalePressStyle(scale: 0.97))
                .padding(.horizontal, Spacing.md)
                .padding(.bottom, 34)
            }

            CrosshairPinView()
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

private struct CrosshairPinView: View {
    var body: some View {
        // The ZStack is centered on screen, which is exactly the map-center
        // coordinate that gets captured (appState.cameraPosition.coordinate).
        // Keep this as a pure targeting reticle; the pin appears only after the
        // user confirms the location.
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 3)
                .frame(width: 24, height: 24)
            Circle()
                .stroke(Color.signalRed, lineWidth: 2)
                .frame(width: 18, height: 18)
            Rectangle()
                .fill(Color.signalRed)
                .frame(width: 2, height: 32)
            Rectangle()
                .fill(Color.signalRed)
                .frame(width: 32, height: 2)
        }
    }
}

private struct ConfirmedPinDropView: View {
    @State private var hasDropped = false
    @State private var isFadingOut = false

    var body: some View {
        ZStack {
            BrightMapsPinImage(size: 42)
                .shadow(color: Color.black.opacity(0.24), radius: 9, x: 0, y: 5)
                .alignmentGuide(HorizontalAlignment.center) { dimension in
                    dimension.width * 0.16
                }
                .alignmentGuide(VerticalAlignment.center) { dimension in
                    dimension.height * 0.96
                }
                .scaleEffect(
                    hasDropped ? 1.0 : 0.86,
                    anchor: UnitPoint(x: 0.16, y: 0.96)
                )
                .offset(y: hasDropped ? 0 : -54)
                .opacity(isFadingOut ? 0 : 1)

            Circle()
                .stroke(Color.signalRed.opacity(0.45), lineWidth: 2)
                .frame(width: hasDropped ? 44 : 10, height: hasDropped ? 44 : 10)
                .opacity(hasDropped && !isFadingOut ? 0 : 0.7)
        }
        .onAppear {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) {
                hasDropped = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation(.easeOut(duration: 0.22)) {
                    isFadingOut = true
                }
            }
        }
    }
}

struct BrightMapsPinImage: View {
    var size: CGFloat

    var body: some View {
        Image("BrightMapsPin")
            .resizable()
            .scaledToFit()
            .frame(width: size * 2, height: size * 2)
    }
}

#Preview {
    HomeView()
        .environmentObject(AppState())
        .environmentObject(LocationManager())
}
