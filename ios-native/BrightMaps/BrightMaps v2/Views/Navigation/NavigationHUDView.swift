import SwiftUI
import CoreLocation

// MARK: - NavigationHUDView
/// Widget-based live-navigation HUD. The full-bleed map remains owned by
/// HomeView; this view renders only the navigation overlay.
struct NavigationHUDView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var preferences: UserPreferences

    let sessionManager: NavigationSessionManager
    let voiceManager: VoiceGuidanceManager

    @Binding var isFreeLook: Bool
    var onEndNavigation: () -> Void
    var onRecenter: () -> Void
    var onOverview: () -> Void
    var gpsSignalLost: Bool = false
    var isLowPowerMode: Bool = false
    var currentStreetName: String? = nil

    @StateObject private var viewModel = NavigationHUDViewModel()
    @StateObject private var navState = LiveNavState()
    @State private var gridState = WidgetGridState()
    @State private var widgetLayoutPreference: WidgetGridLayoutPreference = .oneWide
    @State private var isEditMode = false
    @State private var showLibrary = false
    @State private var isLandscape = false
    @State private var preferredLibrarySlot: Int?
    @State private var editModeTimer: Timer?
    @State private var controlBarFrame: CGRect = .zero
    @State private var nextStepBannerFrame: CGRect = .zero
    @State private var widgetGridFrame: CGRect = .zero
    @State private var positionSyncTask: Task<Void, Never>? = nil
    @State private var comfortRefreshTask: Task<Void, Never>? = nil
    @State private var comfortBadges: [ComfortBadge] = []
    @State private var comfortReroutingAlert: ComfortReroutingAlert?
    @State private var expandedCondition: ConditionDetailKind?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if isEditMode {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { exitEditMode() }
                        .transition(.opacity)
                }

                if isLandscape {
                    landscapeHUD(in: geo)
                } else {
                    portraitHUD(in: geo)
                }
                // The first-run coach-mark overlay is rendered once at the HomeView
                // level (it spans all phases incl. live nav via .tooltipTarget).
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                updateLandscapeState(fallbackSize: geo.size, animated: false)
            }
            .onChange(of: geo.size) { _, newSize in
                updateLandscapeState(fallbackSize: newSize, animated: true)
            }
        }
        .environment(\.logHydrationDrink, { viewModel.logDrink(navState: navState) })
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isEditMode)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: sessionManager.state.isRerouting)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: sessionManager.shadeRerouteSuggestion?.id)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: comfortReroutingAlert)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateLandscapeState(fallbackSize: nil, animated: true)
        }
        .sheet(isPresented: $showLibrary) {
            WidgetLibrarySheet(
                gridState: $gridState,
                navState: navState,
                preferredSlotIndex: preferredLibrarySlot,
                visibleSlotCount: widgetLayoutPreference.visibleSlotCount,
                onInteraction: armEditModeTimer
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $expandedCondition) { kind in
            ConditionDetailSheet(kind: kind)
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: gridState) { _, newState in
            persistGridState(newState)
        }
        .onChange(of: widgetLayoutPreference) { _, newPreference in
            persistLayoutPreference(newPreference)
        }
        .onChange(of: sessionManager.progress) { _, _ in syncNavState() }
        .onChange(of: sessionManager.state) { _, _ in syncNavState() }
        .onChange(of: sessionManager.liveWidgetRevision) { _, _ in syncNavState() }
        .onChange(of: sessionManager.shadeTelemetryAvailable) { _, _ in syncNavState() }
        .onChange(of: appState.selectedRoute) { _, _ in syncNavState() }
        .onChange(of: appState.currentStepIndex) { _, _ in syncNavState() }
        .onChange(of: appState.weatherData) { _, _ in syncNavState() }
        .onChange(of: appState.travelMode) { _, _ in syncNavState() }
        .onChange(of: appState.bikeAssistMode) { _, _ in syncNavState() }
        .onChange(of: locationManager.userLocation) { _, _ in schedulePositionSync() }
        .onChange(of: locationManager.heading) { _, _ in schedulePositionSync() }
        .onAppear {
            loadPersistedGridState()
            viewModel.startNavigation(navState: navState)
            syncNavState()
            startComfortRefresh()
        }
        .onDisappear {
            editModeTimer?.invalidate()
            editModeTimer = nil
            positionSyncTask?.cancel()
            positionSyncTask = nil
            comfortRefreshTask?.cancel()
            comfortRefreshTask = nil
            viewModel.stopNavigation()
        }
        .statusBarHidden(isLandscape)
    }

    @ViewBuilder
    private func portraitHUD(in geo: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                topNavigationHUD
                    .captureGlobalFrame($nextStepBannerFrame)
                    .tooltipTarget(.navInstruction)
                NavControlBarView(
                    navState: navState,
                    voiceManager: voiceManager,
                    onShowFullRoute: onOverview,
                    onRecenter: onRecenter,
                    onEndNavigation: endNavigation
                )
                .captureGlobalFrame($controlBarFrame)
                .tooltipTarget(.navControls)

                rerouteSuggestionBanner
            }
            .padding(.horizontal, 16)
            .padding(.top, topHUDPadding(in: geo))

            Spacer(minLength: 0)

            widgetGrid(layoutMode: .portrait, gridSpacing: 8)
                .frame(maxWidth: min(max(geo.size.width - 32, 0), 430))
                .captureGlobalFrame($widgetGridFrame)
                .tooltipTarget(.navWidgets)
                .padding(.horizontal, 16)
                .padding(.bottom, max(geo.safeAreaInsets.bottom + 8, 16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func landscapeHUD(in geo: GeometryProxy) -> some View {
        let horizontalPad: CGFloat = 16
        let columnGap: CGFloat = 16
        let verticalPad: CGFloat = 8
        let safeLeading = geo.safeAreaInsets.leading
        let safeTrailing = geo.safeAreaInsets.trailing
        let safeTop = geo.safeAreaInsets.top
        let safeBottom = geo.safeAreaInsets.bottom
        let contentWidth = geo.size.width - safeLeading - safeTrailing - horizontalPad * 2 - columnGap
        let columnWidth = max(0, contentWidth / 2)
        let contentHeight = geo.size.height - safeTop - safeBottom - verticalPad * 2
        let gridSpacing: CGFloat = 8
        let columnCount = max(1, widgetLayoutPreference.columnCount)
        let gridRows = max(1, Int(ceil(Double(widgetLayoutPreference.visibleSlotCount) / Double(columnCount))))
        let aspect = widgetLayoutPreference.aspectRatio(for: .landscape)
        let maxWidgetWidth = (columnWidth - gridSpacing * CGFloat(max(0, columnCount - 1))) / CGFloat(columnCount)
        let maxWidgetHeight = (contentHeight - gridSpacing * CGFloat(max(0, gridRows - 1))) / CGFloat(gridRows)
        let widgetWidth = max(64, min(maxWidgetWidth, maxWidgetHeight * aspect))
        let widgetHeight = max(64, widgetWidth / aspect)
        let gridWidth = widgetWidth * CGFloat(columnCount) + gridSpacing * CGFloat(max(0, columnCount - 1))
        let gridHeight = widgetHeight * CGFloat(gridRows) + gridSpacing * CGFloat(max(0, gridRows - 1))

        HStack(alignment: .top, spacing: columnGap) {
            VStack(spacing: 7) {
                topNavigationHUD
                    .frame(maxHeight: .infinity, alignment: .top)
                    .captureGlobalFrame($nextStepBannerFrame)
                NavControlBarView(
                    navState: navState,
                    voiceManager: voiceManager,
                    onShowFullRoute: onOverview,
                    onRecenter: onRecenter,
                    onEndNavigation: endNavigation
                )
                .captureGlobalFrame($controlBarFrame)
            }
            .frame(width: columnWidth, height: contentHeight, alignment: .top)

            VStack {
                widgetGrid(layoutMode: .landscape, gridSpacing: gridSpacing)
                    .frame(width: gridWidth, height: gridHeight, alignment: .topTrailing)
                    .captureGlobalFrame($widgetGridFrame)
                Spacer(minLength: 0)
            }
            .frame(width: columnWidth, height: contentHeight, alignment: .topTrailing)
        }
        .padding(.leading, safeLeading + horizontalPad)
        .padding(.trailing, safeTrailing + horizontalPad)
        .padding(.top, safeTop + verticalPad)
        .padding(.bottom, safeBottom + verticalPad)
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
    }

    /// Surfaces whichever reroute suggestion is currently active — the
    /// real-time, GPS-triggered shade reroute takes priority since it's tied
    /// to the user's actual position, falling back to the periodic forecast
    /// degradation check. Both `shadeRerouteSuggestion` and
    /// `comfortReroutingAlert` were previously computed but never rendered
    /// anywhere — this is the first place either becomes visible to a user.
    @ViewBuilder
    private var rerouteSuggestionBanner: some View {
        if let suggestion = sessionManager.shadeRerouteSuggestion {
            ComfortReroutingBanner(
                alert: ComfortReroutingAlert(
                    triggerLayer: "shade",
                    alertLabel: "A shadier route is available",
                    detailLabel: suggestion.message,
                    severity: "moderate",
                    newRouteAvailable: true,
                    timeCostLabel: shadeRerouteTimeLabel(suggestion)
                ),
                onSwitchRoute: {
                    sessionManager.acceptShadeReroute(routeId: suggestion.alternativeRouteId)
                },
                onKeepGoing: {
                    sessionManager.declineShadeReroute()
                }
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if let alert = comfortReroutingAlert {
            ComfortReroutingBanner(
                alert: alert,
                onSwitchRoute: {
                    withAnimation { comfortReroutingAlert = nil }
                    Task { await appState.rerouteFromCurrentLocation() }
                },
                onKeepGoing: {
                    withAnimation { comfortReroutingAlert = nil }
                }
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func shadeRerouteTimeLabel(_ suggestion: ShadeRerouteSuggestion) -> String? {
        let seconds = suggestion.additionalTimeSeconds
        guard seconds != 0 else { return nil }
        let mins = abs(seconds) / 60
        return seconds > 0 ? "+\(mins) min" : "\(mins) min faster"
    }

    @ViewBuilder
    private var topNavigationHUD: some View {
        let state = BrightMapsLiveActivityStateFactory.contentState(
            from: navState,
            route: appState.selectedRoute,
            isPro: FeatureGate.isEnabled(.liveComfortHUD),
            rerouteAlert: comfortReroutingAlert
        )
        if FeatureGate.isEnabled(.liveComfortHUD) {
            NavigationHUDProView(state: state) { kind in
                expandedCondition = kind
            }
        } else {
            NavigationHUDFreeView(state: state)
        }
    }

    private func widgetGrid(layoutMode: WidgetLayoutMode, gridSpacing: CGFloat) -> some View {
        WidgetGridView(
            gridState: $gridState,
            navState: navState,
            isEditMode: $isEditMode,
            layoutPreference: $widgetLayoutPreference,
            layoutMode: layoutMode,
            gridSpacing: gridSpacing,
            onOpenLibrary: { index in
                preferredLibrarySlot = index
                showLibrary = true
                armEditModeTimer()
            },
            onInteraction: armEditModeTimer
        )
    }

    private func topHUDPadding(in geo: GeometryProxy) -> CGFloat {
        let safeTop = geo.safeAreaInsets.top
        if safeTop > 28 {
            return max(safeTop - 36, 8)
        }
        return 0
    }

    private func syncNavState() {
        viewModel.sync(
            navState: navState,
            appState: appState,
            locationManager: locationManager,
            sessionManager: sessionManager,
            currentStreetName: currentStreetName
        )
    }

    private func startComfortRefresh() {
        comfortRefreshTask?.cancel()
        comfortRefreshTask = Task { @MainActor in
            await refreshComfortBadges()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await refreshComfortBadges()
            }
        }
    }

    private func refreshComfortBadges() async {
        guard FeatureGate.isEnabled(.liveComfortHUD),
              let route = appState.selectedRoute,
              let coordinate = locationManager.userLocation?.coordinate else { return }
        do {
            let routeID = route.backendRouteID ?? route.id.uuidString
            let response = try await BrightMapsAPI.fetchComfortConditions(
                routeID: routeID,
                coordinate: coordinate,
                authToken: appState.sessionToken
            )
            comfortBadges = response.badges
            applyComfortConditions(response)
            await refreshComfortDegradation(route: route, routeID: routeID, coordinate: coordinate)
        } catch {
            comfortBadges = []
        }
    }

    private func refreshComfortDegradation(route: Route, routeID: String, coordinate: CLLocationCoordinate2D) async {
        guard FeatureGate.isEnabled(.comfortRerouting) else { return }
        let encoded = GooglePolylineEncoder.encode(route.polylineCoords)
        let alert = try? await BrightMapsAPI.checkComfortDegradation(
            routeID: routeID,
            coordinate: coordinate,
            remainingEncodedPolyline: encoded,
            aqiScore: navState.aqiValue > 0 ? Double(100 - min(navState.aqiValue, 100)) : nil,
            shadeScore: navState.shadePercentRemaining,
            pollenLevel: navState.pollenLevel.label,
            heatIndexF: navState.feelsLikeFahrenheit > 0 ? navState.feelsLikeFahrenheit : nil,
            authToken: appState.sessionToken
        )
        guard !Task.isCancelled else { return }
        if let alert {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                comfortReroutingAlert = alert
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                if comfortReroutingAlert == alert {
                    withAnimation { comfortReroutingAlert = nil }
                }
            }
        }
    }

    private func applyComfortConditions(_ response: ComfortConditionsResponse) {
        if let score = response.liveComfortScore {
            navState.comfortScore = score
        }
        if let buckets = response.shadeStripBuckets, !buckets.isEmpty {
            navState.shadeSegments = buckets.map { $0 * 100 }
            navState.shadePercentRemaining = (response.shadeAheadFraction ?? buckets.first ?? 0) * 100
        }
        if let aqiValue = response.aqiValue {
            navState.aqiValue = aqiValue
        }
        if let aqiLabel = response.aqiLabel {
            navState.aqiCategory = aqiCategory(from: aqiLabel)
        }
        if let pollenLabel = response.pollenLabel {
            navState.pollenLevel = pollenLevel(from: pollenLabel)
        }
        if let feelsLikeLabel = response.feelsLikeLabel {
            let digits = feelsLikeLabel.filter(\.isNumber)
            if let value = Double(digits) {
                navState.feelsLikeFahrenheit = value
            }
        }
    }

    private func aqiCategory(from label: String) -> LiveNavState.AQICategory {
        switch label.lowercased() {
        case let value where value.contains("good"): return .good
        case let value where value.contains("moderate"): return .moderate
        case let value where value.contains("some"): return .sensitiveGroups
        case let value where value.contains("very"): return .veryUnhealthy
        case let value where value.contains("hazard"): return .hazardous
        default: return .unhealthy
        }
    }

    private func pollenLevel(from label: String) -> LiveNavState.PollenLevel {
        switch label.lowercased() {
        case let value where value.contains("very high"): return .veryHigh
        case let value where value.contains("high"): return .high
        case let value where value.contains("moderate"): return .moderate
        default: return .low
        }
    }

    private func schedulePositionSync() {
        positionSyncTask?.cancel()
        positionSyncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            syncNavState()
        }
    }

    private func updateLandscapeState(fallbackSize: CGSize?, animated: Bool) {
        let orientation = UIDevice.current.orientation
        let nextValue: Bool
        if orientation.isLandscape {
            nextValue = true
        } else if orientation.isPortrait {
            nextValue = false
        } else if let fallbackSize {
            nextValue = fallbackSize.width > fallbackSize.height
        } else {
            nextValue = isLandscape
        }

        let update = { isLandscape = nextValue }
        if animated {
            withAnimation(.spring(duration: 0.35, bounce: 0.05), update)
        } else {
            update()
        }
    }

    private func enterEditMode() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
            isEditMode = true
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        armEditModeTimer()
    }

    private func exitEditMode() {
        editModeTimer?.invalidate()
        editModeTimer = nil
        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
            isEditMode = false
        }
    }

    private func armEditModeTimer() {
        guard isEditMode else { return }
        editModeTimer?.invalidate()
        editModeTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { _ in
            Task { @MainActor in exitEditMode() }
        }
    }

    private func endNavigation() {
        viewModel.stopNavigation()
        onEndNavigation()
    }

    private func persistGridState(_ state: WidgetGridState) {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: "brightmaps.widgetGridState.v2")
        }
        for index in 0..<4 {
            let key = "navWidget_slot\(index + 1)"
            if state.slots.indices.contains(index), let widget = state.slots[index] {
                UserDefaults.standard.set(widget.rawValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private func persistLayoutPreference(_ preference: WidgetGridLayoutPreference) {
        UserDefaults.standard.set(preference.rawValue, forKey: "navWidgetLayout")
        UserDefaults.standard.set(preference.rawValue, forKey: "brightmaps.widgetLayoutPreference.v1")
    }

    private func loadPersistedGridState() {
        if let rawPreference = UserDefaults.standard.string(forKey: "navWidgetLayout")
            ?? UserDefaults.standard.string(forKey: "brightmaps.widgetLayoutPreference.v1"),
           let preference = WidgetGridLayoutPreference(persistedValue: rawPreference) {
            widgetLayoutPreference = preference
            persistLayoutPreference(preference)
        }

        let keyedSlots = (0..<4).map { index -> NavWidgetType? in
            let oneBased = UserDefaults.standard.string(forKey: "navWidget_slot\(index + 1)")
            let zeroBased = UserDefaults.standard.string(forKey: "navWidget_slot\(index)")
            return (oneBased ?? zeroBased).flatMap(NavWidgetType.init(rawValue:))
        }
        if keyedSlots.contains(where: { $0 != nil }) {
            gridState = WidgetGridState(slots: keyedSlots)
            persistGridState(gridState)
            return
        }

        if let oldData = UserDefaults.standard.data(forKey: "brightmaps.widgetGridState"),
           let oldState = try? JSONDecoder().decode(WidgetGridState.self, from: oldData) {
            gridState = oldState
            UserDefaults.standard.removeObject(forKey: "brightmaps.widgetGridState")
            persistGridState(oldState)
            return
        }

        if let data = UserDefaults.standard.data(forKey: "brightmaps.widgetGridState.v2"),
           let state = try? JSONDecoder().decode(WidgetGridState.self, from: data),
           state.slots.count == 4 {
            gridState = state
        } else {
            var defaultState = WidgetGridState()
            defaultState.place(.comfortScore, at: 0)
            defaultState.place(.bikeSpeed, at: 1)
            gridState = defaultState
        }
    }
}

#Preview("Navigation HUD") {
    let appState = AppState()
    appState.activeRouteSteps = RouteStep.demoSteps
    appState.selectedRoute = Route.sampleRoutes[0]
    appState.currentStepIndex = 0

    return ZStack {
        Color(hex: "#0f1a12").ignoresSafeArea()
        NavigationHUDView(
            sessionManager: NavigationSessionManager(),
            voiceManager: VoiceGuidanceManager(),
            isFreeLook: .constant(false),
            onEndNavigation: {},
            onRecenter: {},
            onOverview: {}
        )
        .environmentObject(appState)
        .environmentObject(LocationManager())
        .environmentObject(UserPreferences())
    }
}

private struct GlobalFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private extension View {
    func captureGlobalFrame(_ frame: Binding<CGRect>) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: GlobalFramePreferenceKey.self, value: proxy.frame(in: .global))
            }
        )
        .onPreferenceChange(GlobalFramePreferenceKey.self) { value in
            frame.wrappedValue = value
        }
    }
}
