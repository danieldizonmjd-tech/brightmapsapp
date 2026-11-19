import SwiftUI
import CoreLocation
import UIKit
import UniformTypeIdentifiers

// MARK: - RoutePreviewView
struct RoutePreviewView: View {
    @EnvironmentObject var appState: AppState

    @State private var isStartingNav = false
    @State private var showDepartureOptions = false
    @State private var showPreferencesOptions = false
    @State private var showDatePicker = false
    @State private var pendingDepartureDate = Date()
    @State private var showOriginSearch = false
    @State private var showWaypointSearch = false
    @State private var hasUserSelectedRouteCard = false
    @State private var animatedComfortScore = 0
    @State private var animatedFastestSun = 0
    @State private var animatedComfortSun = 0
    @State private var lastAutoLoadKey: String? = nil
    @State private var routeCardMetrics: [UUID: RouteCardMetrics] = [:]
    @State private var routeHealthProfile: RouteHealthProfile = .fallback
    @State private var selectedTransitDetailRoute: TransitRoute? = nil
    @State private var timeOptimizerViewModel = TimeOptimizerViewModel()
    @State private var showSaveRouteSheet = false
    @State private var showAccount = false
    @State private var saveRouteStatus: String?
    @State private var draggedPlanningStop: PlanningStopKind? = nil

    private var departureLabel: String {
        guard let d = appState.departureDate else { return "Now" }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "h:mm a" : "MMM d, h:mm a"
        return f.string(from: d)
    }

    private var destination: Place {
        appState.selectedDestination ?? Place(
            id: UUID(), placeId: nil, name: "", address: "",
            coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            category: "place", rating: 0, distance: 0, isOpen: nil, hours: "", description: ""
        )
    }

    private var routeSectionHeader: String {
        switch appState.travelMode {
        case .walking:   return "Choose Your Walk"
        case .bicycling: return "Choose Your Ride"
        case .transit:   return "Choose Your Transit"
        }
    }

    private var availableModes: [TravelMode] {
        TravelMode.allCases
    }

    private var displayedRoutes: [Route] {
        guard let selected = appState.selectedRoute else {
            return appState.availableRoutes
        }
        return appState.availableRoutes.map { route in
            route.id == selected.id ? selected : route
        }
    }

    private var routePreferenceConstraintsActive: Bool {
        appState.avoidHighCrimeAreas
            || appState.avoidBusyIntersections
            || appState.restStopsEnabled
            || appState.routeMaxGradePercent < 12
            || appState.routeMaxElevationGainFt < 400
    }

    private var fastestRoute: Route? {
        displayedRoutes.min(by: { $0.durationMinutes < $1.durationMinutes })
    }

    private var comfortLeadRoute: Route? {
        if let selected = appState.selectedRoute, selected.type != .fastest {
            return selected
        }
        return displayedRoutes.first(where: { $0.isRecommended || $0.type != .fastest })
    }

    private var comparisonData: RouteComfortComparison? {
        guard let fastestRoute, let comfortLeadRoute, fastestRoute.id != comfortLeadRoute.id else { return nil }
        return comfortLeadRoute.comfortComparison(
            against: fastestRoute,
            tempF: appState.weatherData.tempF,
            uvIndex: appState.weatherData.uvIndex
        )
    }

    private func selectRoute(_ route: Route) {
        appState.selectRoute(route)
        hasUserSelectedRouteCard = true
        if !route.polylineCoords.isEmpty {
            appState.fitBoundsRequest = FitBoundsRequest(
                coordinates: route.polylineCoords,
                paddingPts: 80
            )
        }
    }

    private func autoLoadRouteIntelligenceIfNeeded() {
        guard appState.selectedRouteNeedsIntelligence,
              !appState.isRouteIntelligenceLoading,
              let route = appState.selectedRoute else { return }
        let key = [
            route.id.uuidString,
            appState.travelMode.rawValue,
            appState.bikeAssistMode.rawValue,
            "\(appState.routeMaxGradePercent)",
            "\(appState.routeMaxElevationGainFt)",
            appState.avoidHighCrimeAreas ? "crime" : "standard",
            appState.avoidBusyIntersections ? "busy" : "normal-intersections",
            appState.restStopsEnabled ? "rest-\(appState.restStopIntervalMinutes)" : "no-rest"
        ].joined(separator: "|")
        guard lastAutoLoadKey != key else { return }
        lastAutoLoadKey = key
        Task { @MainActor in
            _ = await appState.loadRouteIntelligenceForCurrentSelection()
        }
    }

    private func refetchRoutes() {
        guard let dest = appState.selectedDestination else { return }
        Task { await appState.fetchRoutes(to: dest.coordinate) }
    }

    private func departureDate(from label: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        guard let parsed = formatter.date(from: label) else { return nil }
        let calendar = Calendar.current
        let parsedComponents = calendar.dateComponents([.hour, .minute], from: parsed)
        var targetComponents = calendar.dateComponents([.year, .month, .day], from: appState.departureDate ?? Date())
        targetComponents.hour = parsedComponents.hour
        targetComponents.minute = parsedComponents.minute
        return calendar.date(from: targetComponents)
    }

    private func setCustomOrigin(_ place: Place) {
        appState.setPlanningOrigin(place)
        refetchRoutes()
    }

    private enum PlanningStopKind: String {
        case origin
        case waypoint
        case destination
    }

    private func dragProvider(for kind: PlanningStopKind) -> NSItemProvider {
        draggedPlanningStop = kind
        return NSItemProvider(object: kind.rawValue as NSString)
    }

    private func acceptPlanningStopDrop(on target: PlanningStopKind) -> Bool {
        guard let dragged = draggedPlanningStop, dragged != target else {
            draggedPlanningStop = nil
            return false
        }
        draggedPlanningStop = nil
        return reorderPlanningStops(dragged: dragged, target: target)
    }

    private func reorderPlanningStops(dragged: PlanningStopKind, target: PlanningStopKind) -> Bool {
        guard let destination = appState.selectedDestination else { return false }
        switch (dragged, target) {
        case (.waypoint, .destination), (.destination, .waypoint):
            guard let waypoint = appState.tripWaypoint else { return false }
            appState.tripWaypoint = destination
            appState.selectedDestination = waypoint
        case (.origin, .destination), (.destination, .origin):
            guard let origin = appState.customOrigin else { return false }
            appState.setPlanningOrigin(destination)
            appState.selectedDestination = origin
        case (.origin, .waypoint), (.waypoint, .origin):
            guard let origin = appState.customOrigin,
                  let waypoint = appState.tripWaypoint else { return false }
            appState.setPlanningOrigin(waypoint)
            appState.tripWaypoint = origin
        default:
            return false
        }
        refetchRoutes()
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // GO bar at TOP — big time number + GO button immediately visible
            goBarSection

            Divider()

            // Origin / Destination rows (replaces old destination header)
            originDestinationSection

            // Travel mode selector
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableModes) { mode in
                        let selected = appState.travelMode == mode
                        Button {
                            if appState.travelMode != mode {
                                if let dest = appState.selectedDestination {
                                    appState.switchTravelMode(to: mode, destination: dest.coordinate)
                                } else {
                                    appState.travelMode = mode
                                    appState.clearRoutesForModeChange()
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(mode.displayName)
                                    .font(.brightCaption)
                        .fontWeight(.semibold)
                            }
                            .foregroundStyle(selected ? .white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(selected ? Color.accentColor : Color(UIColor.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: selected)
                    }
                }
                .padding(.horizontal, Spacing.md)
            }
            .padding(.bottom, Spacing.sm)

            if appState.travelMode == .bicycling {
                bikeAssistSelector
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, Spacing.sm)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Filter chips row
            filterChipsRow

            if appState.travelMode == .walking || appState.travelMode == .bicycling {
                routeIntelInlineRow
                    .padding(.bottom, Spacing.md)
            } else {
                modeContextRow
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, Spacing.md)
            }

            Divider()

            // Route section header
            Text(routeSectionHeader.uppercased())
                .font(.brightMicro)
                .tracking(1.2)
                .foregroundStyle(Color.labelSecondary)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 10)

            // Route option cards — wrapped in ScrollView so cards don't swallow parent scroll
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    if appState.travelMode == .transit && appState.transitRouteResponse == nil && appState.isRouteFetchInProgress {
                        // Switching into transit from a mode with existing routes seeds
                        // displayedRoutes with placeholder "estimated" routes, so the
                        // generic isEmpty checks below never see it as loading — check
                        // transitRouteResponse directly instead, since that's the only
                        // real signal that transit data hasn't arrived yet.
                        routeLoadingState
                            .padding(.horizontal, Spacing.md)
                    } else if displayedRoutes.isEmpty && appState.isRouteFetchInProgress {
                        routeLoadingState
                            .padding(.horizontal, Spacing.md)
                    } else if appState.travelMode == .transit,
                              let response = appState.transitRouteResponse {
                        ForEach(Array(response.alternatives.enumerated()), id: \.element.id) { index, transitRoute in
                            let locked = index > 0 && !FeatureGate.isEnabled(.transitRouteAlternatives)
                            TransitRouteCard(
                                route: transitRoute,
                                isSelected: appState.selectedTransitRoute?.optionIndex == transitRoute.optionIndex,
                                isLocked: locked,
                                canStartNavigation: FeatureGate.isEnabled(.transitLiveNavigation),
                                onSelect: {
                                    if locked {
                                        PaywallCoordinator.shared.present()
                                        return
                                    }
                                    selectTransitRoute(transitRoute)
                                    selectedTransitDetailRoute = transitRoute
                                },
                                onStartNavigation: {
                                    selectTransitRoute(transitRoute)
                                    if FeatureGate.isEnabled(.transitLiveNavigation) {
                                        appState.startNavigation()
                                    } else {
                                        selectedTransitDetailRoute = transitRoute
                                    }
                                },
                                onUnlock: {
                                    PaywallCoordinator.shared.present()
                                }
                            )
                            .padding(.horizontal, Spacing.md)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    } else if appState.travelMode == .transit {
                        noMatchingRoutesState
                            .padding(.horizontal, Spacing.md)
                    } else {
                        ForEach(Array(displayedRoutes.enumerated()), id: \.element.id) { index, route in
                            let useComfortCard = appState.travelMode == .walking || appState.travelMode == .bicycling
                            if useComfortCard {
                                RouteComparisonCard(
                                    route: route.toComfortRoute(
                                        uvIndex: appState.weatherData.uvIndex,
                                        includeShade: FeatureGate.isEnabled(.shadeRouting)
                                    ),
                                    sourceRoute: route,
                                    metrics: routeCardMetrics[route.id],
                                    isSelected: appState.selectedRoute?.id == route.id,
                                    onTap: { selectRoute(route) },
                                    onSetDepartureTime: { date in
                                        appState.departureDate = date
                                        refetchRoutes()
                                    }
                                )
                                .padding(.horizontal, Spacing.md)
                                .tooltipTarget(.routeCard, active: index == 0)
                            } else {
                                RouteOptionCard(
                                    route: route,
                                    index: index,
                                    travelMode: appState.travelMode,
                                    departureDate: appState.departureDate,
                                    isLongRunningEnrichment: route.backendRouteID.map { appState.longRunningEnrichmentRouteIDs.contains($0) } ?? false,
                                    isSelected: .init(
                                        get: { appState.selectedRoute?.id == route.id },
                                        set: { _ in selectRoute(route) }
                                    ),
                                    onSelect: { selectRoute(route) }
                                )
                                .padding(.horizontal, Spacing.md)
                                .tooltipTarget(.routeCard, active: index == 0)
                            }
                        }

                        if appState.restStopsEnabled,
                           appState.selectedRoute != nil,
                           let response = appState.restStopResponse,
                           !response.restStops.isEmpty {
                            restStopTimelineSection(response)
                                .padding(.horizontal, Spacing.md)
                        }

                    }
                }
                .padding(.top, 10)
                .padding(.bottom, Spacing.md)
            }
            .scrollDisabled(false)
        }
        .onAppear {
            precomputeRouteCardMetrics()
            loadRouteHealthProfile()
            fitRouteCamera()
            animateRouteRevealIfNeeded()
            autoLoadRouteIntelligenceIfNeeded()
        }
        .onChange(of: displayedRoutes.map(\.id)) { _, _ in
            precomputeRouteCardMetrics()
            hasUserSelectedRouteCard = false
            animateRouteRevealIfNeeded()
            autoLoadRouteIntelligenceIfNeeded()
        }
        .onChange(of: routeMetricSignature) { _, _ in
            precomputeRouteCardMetrics()
        }
        .onChange(of: routeHealthProfile) { _, _ in
            precomputeRouteCardMetrics()
        }
        .onChange(of: appState.selectedRoute?.id) { _, _ in
            animateRouteRevealIfNeeded()
            autoLoadRouteIntelligenceIfNeeded()
        }
        .onChange(of: appState.travelMode) { _, _ in
            lastAutoLoadKey = nil
            autoLoadRouteIntelligenceIfNeeded()
        }
        .onChange(of: appState.customOrigin?.id) { _, _ in
            lastAutoLoadKey = nil
            autoLoadRouteIntelligenceIfNeeded()
        }
        .sheet(isPresented: $showWaypointSearch) {
            WaypointSearchSheet(type: .waypoint) { place in
                appState.tripWaypoint = place
                refetchRoutes()
            }
            .environmentObject(appState)
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showOriginSearch) {
            WaypointSearchSheet(type: .origin) { place in
                setCustomOrigin(place)
            }
            .environmentObject(appState)
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPreferencesOptions) {
            RoutePreferencesSheet {
                showPreferencesOptions = false
                refetchRoutes()
            }
            .environmentObject(appState)
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSaveRouteSheet) {
            SaveRouteSheet(destinationName: destination.name.isEmpty ? "Saved route" : destination.name) { name, departureTime, notifyMinutes in
                saveSelectedRoute(name: name, departureTime: departureTime, notifyMinutes: notifyMinutes)
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAccount) {
            AccountView().environmentObject(appState)
        }
        .fullScreenCover(item: $selectedTransitDetailRoute) { transitRoute in
            TransitRouteDetailView(
                route: transitRoute,
                canStartNavigation: FeatureGate.isEnabled(.transitLiveNavigation),
                onStartNavigation: {
                    selectTransitRoute(transitRoute)
                    if FeatureGate.isEnabled(.transitLiveNavigation) {
                        selectedTransitDetailRoute = nil
                        appState.startNavigation()
                    } else {
                        PaywallCoordinator.shared.present()
                    }
                }
            )
        }
    }

    private func selectTransitRoute(_ transitRoute: TransitRoute) {
        if let route = appState.availableRoutes.first(where: { candidate in
            candidate.name == transitRoute.summaryLabel
        }) {
            selectRoute(route)
        }
        appState.selectedTransitRoute = transitRoute
    }

    private func animateRouteRevealIfNeeded() {
        appState.routeRevealStage = .settled
    }

    private var routeMetricSignature: String {
        displayedRoutes.map { route in
            [
                route.id.uuidString,
                "\(route.durationMinutes)",
                "\(Int((route.distanceMiles * 100).rounded()))",
                "\(route.elevationGainFt)",
                "\(route.elevationLossFt)",
                "\(route.elevationProfile.count)",
                "\(Int(route.shadeScore.rounded()))",
                route.enrichmentState.rawValue,
                appState.bikeAssistMode.rawValue
            ].joined(separator: ":")
        }.joined(separator: "|")
    }

    private func precomputeRouteCardMetrics() {
        routeCardMetrics = Dictionary(uniqueKeysWithValues: displayedRoutes.map { route in
            (
                route.id,
                RouteCardMetrics.make(
                    for: route,
                    travelMode: appState.travelMode,
                    bikeAssistMode: appState.bikeAssistMode,
                    healthProfile: routeHealthProfile
                )
            )
        })
    }

    private func loadRouteHealthProfile() {
        Task {
            let profile = await RouteHealthProfile.loadFromHealthKit()
            await MainActor.run {
                routeHealthProfile = profile
            }
        }
    }

    private func routeStatusLabel(for route: Route, needsRouteIntelligence: Bool) -> String {
        let hasElevation = route.elevationProfile.count >= 2
            || route.elevationGainFt > 0
            || route.elevationLossFt > 0
        if needsRouteIntelligence && !hasElevation {
            return "Loading elevation"
        }
        return route.displayName(for: appState.travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting))
    }

    private var bikeAssistSelector: some View {
        HStack(spacing: 8) {
            ForEach(BikeAssistMode.allCases) { mode in
                let selected = appState.bikeAssistMode == mode
                Button {
                    guard appState.bikeAssistMode != mode else { return }
                    appState.bikeAssistMode = mode
                    refetchRoutes()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11, weight: .black))
                        Text(mode.displayName)
                            .font(.brightCaption.weight(.black))
                    }
                    .foregroundStyle(selected ? Color.white : Color.canopyGreen)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(selected ? Color.canopyGreen : Color.canopyGreen.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.canopyGreen.opacity(selected ? 0.0 : 0.22), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var routeLoadingState: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(Color.accentColor)
                Text("Building route options")
                    .font(.brightBody.weight(.bold))
                    .foregroundStyle(Color.labelPrimary)
                Spacer()
            }

            Text(FeatureGate.isEnabled(.shadeRouting)
                 ? "Loading route geometry, elevation, shade, and safety data together."
                 : "Loading route geometry, elevation, and safety data together.")
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var noMatchingRoutesState: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: routePreferenceConstraintsActive ? "slider.horizontal.3" : "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(routePreferenceConstraintsActive ? "No routes fit these preferences" : "No route options found")
                        .font(.brightBody.weight(.black))
                        .foregroundStyle(Color.labelPrimary)
                    Text(routePreferenceConstraintsActive
                         ? "Try relaxing rest stops, grade, safety, or intersection avoidance and search again."
                         : "Check the destination or try a different travel mode.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func animateComparisonCounters() {
        guard let comparisonData else { return }
        let light = UIImpactFeedbackGenerator(style: .light)
        let steps = 20
        for step in 1...steps {
            let delay = Double(step) * 0.03
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                animatedComfortScore = Int((Double(comparisonData.comfortScore) * Double(step) / Double(steps)).rounded())
                animatedFastestSun = Int((Double(comparisonData.fastest.directSunMinutes) * Double(step) / Double(steps)).rounded())
                animatedComfortSun = Int((Double(comparisonData.comfort.directSunMinutes) * Double(step) / Double(steps)).rounded())
                if step == 7 || step == 13 || step == 20 {
                    light.impactOccurred()
                }
            }
        }
    }

    private var routeIntelInlineRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("LIVE CONDITIONS")
                    .font(.brightNano.weight(.black))
                    .tracking(1.1)
                    .foregroundStyle(Color.forestGreen)

                Spacer()

                Text("Updated now")
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.labelSecondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                inlineIntelMetric(
                    title: "AQI",
                    value: "\(appState.weatherData.aqiValue)",
                    subtitle: appState.weatherData.aqiLabel,
                    tint: appState.weatherData.aqiColor
                )
                inlineIntelMetric(
                    title: "TEMP",
                    value: "\(Int(appState.weatherData.tempF.rounded()))°",
                    subtitle: "Now",
                    tint: appState.weatherData.weatherIconColor
                )
                inlineIntelMetric(
                    title: "UV",
                    value: uvRouteValue,
                    subtitle: uvRouteLabel,
                    tint: uvRouteColor
                )
                if FeatureGate.isEnabled(.pollenDisplay), !livePollenValue.isEmpty {
                    inlineIntelMetric(
                        title: "POLLEN",
                        value: livePollenValue,
                        subtitle: livePollenSubtitle,
                        tint: livePollenColor
                    )
                }
                if appState.restStopsEnabled {
                    inlineIntelMetric(
                        title: "STOPS",
                        value: appState.isFetchingRouteRestStops ? "Loading" : "\(appState.restStopResponse?.foundStops.count ?? appState.routeRestStops.count)",
                        subtitle: "\(appState.restStopIntervalMinutes)m",
                        tint: .skyBlue
                    )
                }
            }

            if appState.restStopsEnabled,
               let response = appState.restStopResponse,
               !response.restStops.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(response.restStops) { stop in
                            routeRestStopChip(stop)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private var livePollenValue: String {
        let selected = appState.selectedRoute
        let route = selected ?? displayedRoutes.max(by: { $0.pollenIndex < $1.pollenIndex })
        let category = normalizedPollenText(route?.pollenCategory)
        if let category, !category.isEmpty { return category }
        let index = route?.pollenIndex ?? 0
        switch index {
        case 4...: return "High"
        case 3: return "Mod"
        case 1...2: return "Low"
        default: return ""
        }
    }

    private var livePollenSubtitle: String {
        let index = appState.selectedRoute?.pollenIndex
            ?? displayedRoutes.map(\.pollenIndex).max()
            ?? 0
        return index > 0 ? "Today" : "Live"
    }

    private var livePollenColor: Color {
        let text = livePollenValue.lowercased()
        if text.contains("high") { return .brightAmber }
        if text.contains("mod") { return .brightAmber }
        return .forestGreenLight
    }

    private func normalizedPollenText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !value.localizedCaseInsensitiveContains("unavailable"),
              !value.localizedCaseInsensitiveContains("checking") else {
            return nil
        }
        let cleaned = value
            .replacingOccurrences(of: "Pollen is ", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " pollen", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Pollen ", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned.capitalized
    }

    private func inlineIntelMetric(title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.brightNano.weight(.black))
                    .tracking(0.6)
                    .foregroundStyle(Color.labelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(Color.labelPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(subtitle)
                .font(.brightNano.weight(.bold))
                .foregroundStyle(Color.labelSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 1)
        )
    }

    private func liveIntelChip(icon: String, title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(title.uppercased())
                    .font(.brightNano.weight(.black))
                    .tracking(0.8)
            }
            .foregroundStyle(tint)
            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(tint.opacity(0.22), lineWidth: 1))
    }

    private func restStopChip(_ stop: RestStop) -> some View {
        HStack(spacing: 7) {
            Image(systemName: stop.kind.icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(stop.kind.color, in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(stop.kind.label)
                    .font(.brightMicro.weight(.bold))
                    .foregroundStyle(.white)
                Text(restStopDistance(stop))
                    .font(.brightNano)
                    .foregroundStyle(Color.white.opacity(0.68))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.16), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 1))
    }

    private func restStopDistance(_ stop: RestStop) -> String {
        let meters = stop.distanceAlongRouteMeters
        if meters >= 1000 {
            return String(format: "%.1f km in", meters / 1000.0)
        }
        return "\(Int(meters.rounded())) m in"
    }

    private func routeRestStopChip(_ stop: RestStopRouteStop) -> some View {
        HStack(spacing: 7) {
            Image(systemName: stop.noStopFound ? "exclamationmark.circle.fill" : "toilet")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(stop.noStopFound ? Color.labelSecondary : Color(hex: "#0F6E56"), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(stop.noStopFound ? "No restroom found" : stop.placeTypeLabel)
                    .font(.brightMicro.weight(.bold))
                    .foregroundStyle(.white)
                Text(stop.noStopLabel ?? stop.targetElapsedLabel)
                    .font(.brightNano)
                    .foregroundStyle(Color.white.opacity(0.68))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.16), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 1))
    }

    private func restStopTimelineSection(_ response: RestStopRouteResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("REST STOPS")
                    .font(.brightMicro.weight(.black))
                    .tracking(1.1)
                    .foregroundStyle(Color.labelSecondary)

                Spacer()

                if !response.foundStops.isEmpty {
                    Text(response.stopAddedTimeLabel)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#BA7517"))
                }
            }

            ForEach(response.restStops) { stop in
                RestStopTimelineRow(stop: stop)
            }
        }
        .padding(14)
        .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(hex: "#D4A843").opacity(0.28), lineWidth: 1)
        )
    }

    private var uvRouteLabel: String {
        switch appState.weatherData.uvIndex {
        case 0..<3: return "Low"
        case 3..<6: return "Moderate"
        case 6..<8: return "High"
        default: return "Very high"
        }
    }

    private var uvRouteValue: String {
        "\(Int(appState.weatherData.uvIndex.rounded()))"
    }

    private var uvRouteColor: Color {
        switch appState.weatherData.uvIndex {
        case 0..<3: return .safeGreen
        case 3..<6: return .brightAmber
        default: return .dangerRed
        }
    }

    // MARK: - Origin / Destination Section
    @ViewBuilder
    private var originDestinationSection: some View {
        VStack(spacing: 0) {
            // Row 1: Origin (My Location or custom) — tappable to change
            Button { showOriginSearch = true } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.accentColor).frame(width: 28, height: 28)
                        Image(systemName: "location.fill")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    }
                    Text(appState.customOrigin?.name ?? "My Location")
                        .font(.brightBody)
                        .foregroundStyle(appState.customOrigin != nil ? Color.labelPrimary : Color.labelSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13)).foregroundStyle(Color.labelTertiary)
                }
                .frame(height: 44)
                .padding(.horizontal, Spacing.md)
            }
            .buttonStyle(.plain)
            .onDrag { dragProvider(for: .origin) }
            .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                acceptPlanningStopDrop(on: .origin)
            }

            // Connector
            connectorLine

            // Waypoint row — shown when a stop has been added
            if let wp = appState.tripWaypoint {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.brightAmber).frame(width: 28, height: 28)
                        Image(systemName: "mappin")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    }
                    Text(wp.name)
                        .font(.brightBody)
                        .foregroundStyle(Color.labelPrimary)
                    Spacer()
                    Button {
                        appState.tripWaypoint = nil
                        refetchRoutes()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.labelSecondary)
                            .frame(width: 24, height: 24)
                            .background(Color.labelPrimary.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 44)
                .padding(.horizontal, Spacing.md)
                .onDrag { dragProvider(for: .waypoint) }
                .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                    acceptPlanningStopDrop(on: .waypoint)
                }
                connectorLine
            }

            // Row 2: Destination
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: destination.category, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(destination.name)
                        .font(.brightBody)
                        .foregroundStyle(Color.labelPrimary)
                    Text(String(format: "%.1f mi away", destination.distance))
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        appState.screenState = .home
                        appState.availableRoutes = []
                        appState.selectedRoute = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.labelSecondary)
                        .frame(width: 26, height: 26)
                        .background(Color.labelPrimary.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 44)
            .padding(.horizontal, Spacing.md)
            .onDrag { dragProvider(for: .destination) }
            .onDrop(of: [UTType.text], isTargeted: nil) { _ in
                acceptPlanningStopDrop(on: .destination)
            }

            // Row 3: Add Stop (hidden once a waypoint is set)
            if appState.tripWaypoint == nil {
                Button { showWaypointSearch = true } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.accentColor, lineWidth: 1.5)
                                .frame(width: 28, height: 28)
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text("Add Stop")
                            .font(.brightBody)
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                    }
                    .frame(height: 44)
                    .padding(.horizontal, Spacing.md)
                }
                .buttonStyle(.plain)
                .opacity(0.75)
            }
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.xs)
    }

    private var connectorLine: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: 14 + Spacing.md)
            Rectangle()
                .fill(Color.labelTertiary.opacity(0.3))
                .frame(width: 1.5, height: 10)
            Spacer()
        }
    }

    // MARK: - Filter Chips Row
    @ViewBuilder
    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Now ▾
                Button {
                    if appState.travelMode == .transit && !FeatureGate.isEnabled(.transitDepartureTimePicker) {
                        PaywallCoordinator.shared.present()
                        return
                    }
                    pendingDepartureDate = appState.departureDate ?? Date()
                    showDepartureOptions = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: appState.travelMode == .transit && !FeatureGate.isEnabled(.transitDepartureTimePicker) ? "lock.fill" : (appState.departureDate == nil ? "clock" : "clock.fill"))
                            .font(.system(size: 10, weight: .semibold))
                        Text(appState.travelMode == .transit && !FeatureGate.isEnabled(.transitDepartureTimePicker) ? "Leaving now" : departureLabel)
                            .font(.brightCaption)
                            .fontWeight(.semibold)
                        if appState.travelMode != .transit || FeatureGate.isEnabled(.transitDepartureTimePicker) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .foregroundStyle(appState.departureDate == nil ? Color.labelPrimary : Color.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(appState.departureDate == nil ? Color(UIColor.secondarySystemBackground) : Color.accentColor.opacity(0.12))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .confirmationDialog("Departure Time", isPresented: $showDepartureOptions) {
                    Button("Leave now") {
                        appState.departureDate = nil
                        refetchRoutes()
                    }
                    Button("Choose time") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            showDatePicker = true
                        }
                    }
                    if appState.departureDate != nil {
                        Button("Clear", role: .destructive) {
                            appState.departureDate = nil
                            refetchRoutes()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $showDatePicker) {
                    DepartureTimePickerSheet(
                        selectedDate: $pendingDepartureDate,
                        onConfirm: { date in
                            appState.departureDate = date
                            showDatePicker = false
                            refetchRoutes()
                        },
                        onCancel: { showDatePicker = false }
                    )
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
                }

                let preferencesActive = routePreferenceConstraintsActive
                Button {
                    if FeatureGate.isEnabled(.comfortPreferences) && appState.isSignedIn {
                        showPreferencesOptions = true
                    } else {
                        PaywallCoordinator.shared.present()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Preferences")
                            .font(.brightCaption)
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(preferencesActive ? .white : Color.labelPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(preferencesActive ? Color.accentColor : Color(UIColor.secondarySystemBackground))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Spacing.md)
        }
        .padding(.vertical, Spacing.sm)
    }

    // MARK: - GO Bar
    @ViewBuilder
    private var goBarSection: some View {
        let needsRouteIntelligence = appState.selectedRouteNeedsIntelligence

        HStack(spacing: 14) {
            // Left: Route summary
            VStack(alignment: .leading, spacing: 2) {
                if let route = appState.selectedRoute {
                    let eta = etaBaseDate.addingTimeInterval(TimeInterval(route.durationMinutes * 60))
                    DurationMetricText(minutes: route.durationMinutes, numberSize: 34, unitScale: 0.52)
                    Text("ETA \(etaFormatted(eta)) • \(String(format: "%.1f mi", route.distanceMiles))")
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(Color.white.opacity(0.78))
                    Text(routeStatusLabel(for: route, needsRouteIntelligence: needsRouteIntelligence))
                        .font(.brightMicro.weight(.black))
                        .tracking(1.0)
                        .foregroundStyle(Color.electricGreen.opacity(0.92))
                } else {
                    Text("– min")
                        .font(.brightMetric)
                        .foregroundStyle(.white)
                    Text("Select a route")
                        .font(.brightCaption)
                        .foregroundStyle(Color.white.opacity(0.72))
                }
            }

            Spacer()

            // Share button — visible when a route is selected
            if let route = appState.selectedRoute {
                Button {
                    if appState.isSignedIn {
                        showSaveRouteSheet = true
                    } else {
                        showAccount = true
                    }
                } label: {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.electricGreen)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.13), in: Circle())
                }
                .accessibilityLabel("Save this route")
                .buttonStyle(.plain)

                ShareRouteButton(
                    route: route,
                    destination: destination.name,
                    fastestRoute: fastestRoute,
                    metrics: routeCardMetrics[route.id],
                    travelMode: appState.travelMode
                )
            }

            // Right: GO button
            Button {
                guard !isStartingNav else { return }
                isStartingNav = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                appState.startNavigation()

                Task { @MainActor in
                    if needsRouteIntelligence {
                        Task { @MainActor in
                            _ = await appState.loadRouteIntelligenceForCurrentSelection()
                        }
                    }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    isStartingNav = false
                }
            } label: {
                ZStack {
                    if isStartingNav {
                        ProgressView().tint(.white)
                    } else {
                        Text("GO")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.82)
                    }
                }
                .frame(width: 60, height: 46)
                .background(
                    LinearGradient(
                        colors: [goButtonColor, Color.electricGreen.opacity(0.78), Color.pulseBlue.opacity(0.44)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .scaleEffect(isStartingNav ? 0.95 : 1.0)
                .shadow(color: goButtonColor.opacity(0.4), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(appState.selectedRoute == nil || isStartingNav)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isStartingNav)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: needsRouteIntelligence)
            .tooltipTarget(.startNavigation)
        }
        .padding(12)
        .brightGlass(cornerRadius: 22, tint: .canopyGreen, depth: 0.26, borderOpacity: 0.54)
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, Spacing.md)
        .padding(.top, Spacing.sm)
    }

    private func saveSelectedRoute(name: String, departureTime: Date, notifyMinutes: Int) {
        let token = appState.sessionToken
        guard FeatureGate.isEnabled(.savedRoutes),
              let route = appState.selectedRoute,
              !token.isEmpty else {
            showAccount = true
            return
        }

        Task {
            do {
                try await BrightMapsAPI.addFavoriteRoute(
                    routeId: route.backendRouteID ?? route.id.uuidString,
                    name: name,
                    origin: appState.customOrigin?.name ?? "Current location",
                    destination: destination.name.isEmpty ? "Destination" : destination.name,
                    distanceM: route.distanceMiles * Units.metersPerMile,
                    durationMinutes: route.durationMinutes,
                    shadePct: route.shadeScore,
                    comfortScore: Double(route.routeComfortScore ?? route.comfortScoreValue),
                    token: token
                )
                await MainActor.run {
                    saveRouteStatus = "Saved for your routes"
                    showSaveRouteSheet = false
                }
            } catch {
                await MainActor.run {
                    saveRouteStatus = "Could not save this route right now"
                }
            }
        }
        _ = departureTime
        _ = notifyMinutes
    }

    // MARK: - Mode context row (non-walking)
    @ViewBuilder
    private var modeContextRow: some View {
        HStack(spacing: 8) {
            switch appState.travelMode {
            case .bicycling:
                let totalElev = appState.availableRoutes.map(\.elevationGainFt).max() ?? 0
                contextBadge(icon: "arrow.up.right", text: "↑ \(totalElev) ft max gain", color: .brightAmber)
                contextBadge(icon: "bicycle",        text: "Bike lanes available",            color: .safeGreen)
            case .transit:
                if let transitRoute = appState.selectedTransitRoute {
                    contextBadge(icon: "tram.fill", text: transitRoute.summaryLabel, color: .skyBlue)
                    contextBadge(icon: "clock.fill", text: transitRoute.localArrivalLabel, color: .safeGreen)
                } else {
                    contextBadge(icon: "tram.fill", text: "Transit options", color: .skyBlue)
                }
            case .walking:
                EmptyView()
            }
            Spacer()
        }
    }

    private func contextBadge(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.brightMicro)
                .fontWeight(.semibold)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    private var goButtonColor: Color {
        switch appState.travelMode {
        case .walking:   return Color.accentColor
        case .bicycling: return Color.safeGreen
        case .transit:   return Color.skyBlue
        }
    }

    private func etaFormatted(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "h:mm a"
        return fmt.string(from: date)
    }

    private var etaBaseDate: Date {
        appState.departureDate ?? Date()
    }

    private var nextDepartureTime: String {
        let idx = appState.availableRoutes.count % 4
        let minsList = [3, 7, 12, 18]
        let mins = minsList[idx]
        let dept = Date().addingTimeInterval(TimeInterval(mins * 60))
        let fmt = DateFormatter()
        fmt.dateFormat = "h:mm a"
        return fmt.string(from: dept)
    }

    private func fitRouteCamera() {
        let allCoords = appState.availableRoutes.flatMap { $0.polylineCoords }
        guard !allCoords.isEmpty else { return }
        appState.fitBoundsRequest = FitBoundsRequest(
            nonce: UUID(),
            coordinates: allCoords,
            paddingPts: 60
        )
    }
}

// MARK: - WaypointSearchSheet
private struct WaypointSearchSheet: View {
    enum SearchType { case origin, waypoint }

    let type: SearchType
    let onSelect: (Place) -> Void

    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var activeSearchID = UUID()
    private let resultMemory = SearchResultMemory.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search field
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.labelSecondary)
                    TextField(
                        type == .origin ? "Search origin" : "Search for a stop",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { runSearch(query: query, distanceFirst: true) }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }
                }
                .padding(12)
                .background(Color(UIColor.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.md)

                if type == .origin {
                    // "Use current location" option
                    Button {
                        appState.resetPlanningOriginToCurrentLocation()
                        if let dest = appState.selectedDestination {
                            Task { await appState.fetchRoutes(to: dest.coordinate) }
                        }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle().fill(Color.accentColor).frame(width: 36, height: 36)
                                Image(systemName: "location.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            Text("Use My Current Location")
                                .font(.brightBody)
                                .foregroundStyle(Color.labelPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 60 + Spacing.md)
                }

                if isSearching {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if results.isEmpty && query.trimmingCharacters(in: .whitespaces).isEmpty {
                    // Empty state — guide the user
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.labelTertiary)
                        Text(type == .origin ? "Search for an address or place" : "Search for a stop")
                            .font(.brightBody)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    Spacer()
                } else if results.isEmpty && !query.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "mappin.slash")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.labelTertiary)
                        Text("No results for \"\(query)\"")
                            .font(.brightBody)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { place in
                                Button {
                                    selectPlace(place)
                                } label: {
                                    HStack(spacing: 12) {
                                        PlaceCategoryIcon(category: place.category, size: 36)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(place.name)
                                                .font(.brightBody)
                                                .foregroundStyle(Color.labelPrimary)
                                            if !place.address.isEmpty {
                                                Text(place.address)
                                                    .font(.brightCaption)
                                                    .foregroundStyle(Color.labelSecondary)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, Spacing.md)
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(.plain)
                                Divider().padding(.leading, 60 + Spacing.md)
                            }
                        }
                    }
                    .padding(.top, Spacing.sm)
                }
            }
            .navigationTitle(type == .origin ? "Set Origin" : "Add Stop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onChange(of: query) { _, q in
            runSearch(query: q, distanceFirst: false)
        }
        .onDisappear { searchTask?.cancel() }
    }

    // MARK: - Helpers

    private func runSearch(query q: String, distanceFirst: Bool) {
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else {
            activeSearchID = UUID()
            results = []
            isSearching = false
            return
        }
        searchTask?.cancel()
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        let near = searchAnchor
        let cacheKey = plannerSearchCacheKey(query: trimmed, near: near, distanceFirst: distanceFirst)
        if let cached = resultMemory.places(for: cacheKey) {
            results = cached
            isSearching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: distanceFirst ? 0 : 180_000_000)
            guard !Task.isCancelled else {
                await MainActor.run { isSearching = false }
                return
            }
            let r = await resolvePlannerSearch(query: trimmed, near: near, distanceFirst: distanceFirst)
            guard !Task.isCancelled else {
                await MainActor.run { isSearching = false }
                return
            }
            await MainActor.run {
                guard activeSearchID == searchID,
                      trimmed == query.trimmingCharacters(in: .whitespaces) else { return }
                resultMemory.store(r, for: cacheKey)
                results = r
                isSearching = false
            }
        }
    }

    private var searchAnchor: CLLocationCoordinate2D? {
        if type == .origin {
            return appState.cameraPosition.coordinate
        }
        return appState.selectedDestination?.coordinate
            ?? appState.cameraPosition.coordinate
    }

    private func resolvePlannerSearch(
        query: String,
        near: CLLocationCoordinate2D?,
        distanceFirst: Bool
    ) async -> [Place] {
        if distanceFirst {
            if let text = try? await BrightMapsAPI.textSearch(query: query, near: near, radius: 25000),
               !text.isEmpty {
                return text
            }
            return (try? await BrightMapsAPI.autocomplete(query: query, near: near)) ?? []
        }

        return (try? await BrightMapsAPI.autocomplete(query: query, near: near)) ?? []
    }

    // Resolve real coordinates via place detail when autocomplete returns (0,0).
    private func selectPlace(_ place: Place) {
        Task {
            var resolved = place
            if place.coordinate.latitude == 0 && place.coordinate.longitude == 0,
               let placeId = place.placeId, !placeId.isEmpty {
                resolved = (try? await BrightMapsAPI.fetchPlaceDetail(
                    placeId: placeId,
                    near: searchAnchor
                )) ?? place
            }
            await MainActor.run {
                onSelect(resolved)
                dismiss()
            }
        }
    }

    private func plannerSearchCacheKey(
        query: String,
        near location: CLLocationCoordinate2D?,
        distanceFirst: Bool
    ) -> String {
        let normalized = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let location else { return "planner|\(type)|\(normalized)|none|\(distanceFirst)" }
        let lat = (location.latitude * 100).rounded() / 100
        let lng = (location.longitude * 100).rounded() / 100
        return "planner|\(type)|\(normalized)|\(lat),\(lng)|\(distanceFirst)"
    }
}

private struct RoutePreferencesSheet: View {
    @EnvironmentObject var appState: AppState
    let onDone: () -> Void

    private let maxGradeOptions = [4, 6, 8, 10, 12, 15, 20]
    private let elevationGainOptions = [100, 200, 300, 400, 600, 800, 1200]
    private let restStopIntervals = [20, 30, 45, 60]

    var body: some View {
        NavigationStack {
            Form {
                Section("Terrain") {
                    Picker("Max grade", selection: $appState.routeMaxGradePercent) {
                        ForEach(maxGradeOptions, id: \.self) { value in
                            Text("\(value)%").tag(value)
                        }
                    }
                    Picker("Max elevation gain", selection: $appState.routeMaxElevationGainFt) {
                        ForEach(elevationGainOptions, id: \.self) { value in
                            Text("+\(value) ft").tag(value)
                        }
                    }
                }

                Section("Safety") {
                    Toggle("Avoid high-crime areas", isOn: $appState.avoidHighCrimeAreas)
                    Toggle("Avoid busy intersections", isOn: $appState.avoidBusyIntersections)
                }

                if FeatureGate.isEnabled(.pathQualityAvoidancePreferences) {
                    Section("Path Quality") {
                        Toggle("Avoid gravel and unpaved paths", isOn: $appState.avoidGravel)
                        Toggle("Avoid steep grades", isOn: $appState.avoidSteepGrades)
                    }
                }

                Section("Rest Stops") {
                    RestStopPreferenceRow(
                        isEnabled: appState.restStopsEnabled,
                        isLocked: !FeatureGate.isEnabled(.restStops),
                        isLoading: appState.restStopLoading,
                        error: appState.restStopError,
                        onToggle: { enabled in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                appState.setRestStopsEnabled(enabled)
                            }
                        },
                        onUnlock: {
                            PaywallCoordinator.shared.present()
                        }
                    )

                    if appState.restStopsEnabled {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Needed every")
                                .font(.brightCaption.weight(.bold))
                                .foregroundStyle(Color.labelSecondary)

                            RestStopIntervalPicker(
                                intervals: restStopIntervals,
                                selectedInterval: appState.restStopIntervalMinutes,
                                onSelect: { appState.setRestStopInterval($0) }
                            )
                        }
                        .padding(.vertical, 4)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            .navigationTitle("Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                        .fontWeight(.bold)
                }
            }
        }
    }
}

#Preview {
    let state = AppState()
    state.availableRoutes = Route.sampleRoutes
    state.selectedRoute = Route.sampleRoutes.first
    state.selectedDestination = Place.hardcodedPlaces[1]
    return RoutePreviewView()
        .environmentObject(state)
        .background(Color.sheetBackground)
}
