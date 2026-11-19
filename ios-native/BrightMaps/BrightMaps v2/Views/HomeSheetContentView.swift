import SwiftUI
import CoreLocation

/*
 Strava explore feature diagnosis, June 2026:
 - Round trip: the Explore "Loop" tap calls AppState.loadRoundTripExploreRoutes() immediately with a fixed 3 km target and sends POST /api/v1/routes/roundtrip. The backend actually returns route-shaped objects under "routes", not the prompt's example "loops" shape, and BrightMapsAPI parses those into Route successfully. The break is UX/state wiring: there is no round-trip configurator or in-panel loop result list; the flow jumps to the generic route preview path, so Explore mode never shows the requested generate/select/navigate loop panel.
 - Trails: the Explore "Trails" tap calls AppState.loadTrailDiscoveryExplore(), which fetches GET /api/v1/explore/trails and stores a MapLayerData line layer. The map can draw those lines, but the bottom sheet has no trail filter row, no trail cards, no selected trail state, and no "Route Here" path. Errors are only stored in mapLayerError and are not rendered in the Explore panel.
 - Comfort corridors: the Explore "Comfort" tap calls AppState.loadComfortCorridorsExplore(), which fetches GET /api/v1/explore/comfort-corridors and stores a MapLayerData line layer. The backend returns corridor_id, geometry, distance_m, shade_pct, comfort_score, and labels, but no dedicated name/center fields. The break is rendering: no horizontal suggestions panel reads the corridor data, no card tap updates map focus, and no "Walk Here" CTA exists.
 - Wander: the Explore "Wander" tap calls AppState.loadWanderLoops() and the local backend router defines POST /api/v1/routes/wander, but live Railway currently returns 404 for that path. The iOS panel also only has an auto-fetching slider and summary text; it lacks a "Find Loops" button, loop cards, selected loop state, and Pro teaser rendering. Production requires a backend redeploy before this endpoint can work on physical devices.
 */

// MARK: - Shared Press Style (used across home + search overlay)
struct ScalePressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - HomeSheetContentView
struct HomeSheetContentView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var preferences: UserPreferences
    @State private var showSavedRoutes = false
    @State private var showOriginPicker = false

    private let categoryPills: [(label: String, category: String)] = []

    private let quickActions: [(emoji: String, label: String, color: Color)] = []  // removed

    private let findNearbyCategories: [(label: String, nearbyType: String)] = [
        ("Food",     "restaurant"),
        ("Coffee",   "coffee"),
        ("Gas",      "gas_station"),
        ("Grocery",  "grocery_or_supermarket"),
        ("Pharmacy", "pharmacy"),
        ("Bank",     "bank"),
        ("Park",     "park"),
        ("More",     ""),
    ]

    private var recentPlaces: [Place] {
        Array(appState.recentSearches.prefix(6))
    }

    private var showRecentSection: Bool {
        !appState.recentSearches.isEmpty
    }

    private var quickLocationItems: [(key: String, label: String, icon: String, tint: Color)] {
        [
            ("home", "Home", "house.fill", .forestGreen),
            ("work", "Work", "briefcase.fill", .sageGreen),
            ("school", "School", "graduationcap.fill", .skyBlue),
        ]
    }

    private var timeOfDayGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "morning ☀️" }
        if hour < 17 { return "afternoon 🌤" }
        return "evening 🌙"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // MARK: Hero Search Bar
            VStack(alignment: .leading, spacing: 8) {
                heroSearchRow
                    .padding(.horizontal, Spacing.md)
                    .tooltipTarget(.searchBar)

                planningOriginRow
                    .padding(.horizontal, Spacing.md)
            }
            .padding(.top, 2)
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Explore")
                exploreControlCard
                    .padding(.horizontal, Spacing.md)
                    .tooltipTarget(.exploreOptions)
                exploreResultsPanel
                    .padding(.horizontal, Spacing.md)
            }
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Saved")
                VStack(spacing: 0) {
                    savedRoutesRow
                    Divider().padding(.leading, 58)
                    ForEach(quickLocationItems, id: \.key) { item in
                        quickLocationRow(item)
                        if item.key != quickLocationItems.last?.key {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
                .brightGlass(cornerRadius: 24, tint: .aquaBlue, depth: 0.08, borderOpacity: 0.40)
                .padding(.horizontal, Spacing.md)
            }
            .padding(.top, 4)

            if showRecentSection {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Recents")
                    VStack(spacing: 0) {
                        ForEach(Array(recentPlaces.enumerated()), id: \.element.id) { index, place in
                            recentPlaceRow(place)
                            if index != recentPlaces.count - 1 {
                                Divider().padding(.leading, 58)
                            }
                        }
                    }
                    .brightGlass(cornerRadius: 24, tint: .pulseBlue, depth: 0.08, borderOpacity: 0.34)
                    .padding(.horizontal, Spacing.md)
                }
                .padding(.top, 14)
            }
        }
        .sheet(isPresented: $showSavedRoutes) {
            SavedRoutesView()
        }
        .sheet(isPresented: $showOriginPicker) {
            OriginPickerSheet(
                onSelect: { place in
                    appState.setPlanningOrigin(place)
                    showOriginPicker = false
                },
                onUseCurrentLocation: {
                    appState.resetPlanningOriginToCurrentLocation()
                    showOriginPicker = false
                }
            )
            .environmentObject(appState)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func openSearch(query: String) {
        appState.pendingSearchQuery = query
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            appState.screenState = .search
        }
    }

    private func openPlace(_ place: Place) {
        appState.selectedDestination = place
        appState.addRecentSearch(place)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            appState.screenState = .placeDetail
        }
    }

    // MARK: - Hero Search Bar
    private var heroSearchRow: some View {
        HStack(spacing: 10) {
            Button { openSearch(query: "") } label: {
                heroSearchBar
                    .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(scale: 0.97))

            Button {
                appState.beginPinpointDestinationSelection()
            } label: {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(Color.canopyGreen)
                    .frame(width: 54, height: 68)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.electricGreen.opacity(0.34), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 7, x: 0, y: 3)
            }
            .buttonStyle(ScalePressStyle(scale: 0.94))
            .accessibilityLabel("Pick destination on map")
        }
    }

    private var heroSearchBar: some View {
        HStack(spacing: 14) {
            BrightMapsLogoMark(size: 40, glow: false)

            VStack(alignment: .leading, spacing: 0) {
                Text("Where to?")
                    .font(.brightHeadline)
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.78)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .black))
                    Text("Search BrightMaps")
                        .font(.brightSmall.weight(.bold))
                }
                .foregroundStyle(Color.electricGreen.opacity(0.92))
            }

            Spacer()

            Image(systemName: "arrow.up.right")
                .font(.system(size: 14, weight: .black))
                .foregroundStyle(Color.canopyGreen)
                .frame(width: 36, height: 36)
                .background(Color.forestGreen.opacity(0.12), in: Circle())
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .brightGlass(cornerRadius: 24, tint: .canopyGreen, depth: 0.28, borderOpacity: 0.58)
    }

    private var planningOriginRow: some View {
        HStack(spacing: 10) {
            Button {
                showOriginPicker = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: appState.customOrigin == nil ? "location.fill" : "mappin.and.ellipse")
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(Color.forestGreen)
                    Text("Start")
                        .font(.brightMicro.weight(.bold))
                        .foregroundStyle(Color.labelSecondary)
                    Text(appState.customOrigin?.name ?? "My Location")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                        .minimumScaleFactor(0.78)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.forestGreen.opacity(0.22), lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressStyle(scale: 0.98))

            if appState.customOrigin != nil {
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                        appState.resetPlanningOriginToCurrentLocation()
                    }
                } label: {
                    Image(systemName: "location.circle.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color.forestGreen)
                        .frame(width: 38, height: 38)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.forestGreen.opacity(0.22), lineWidth: 1)
                        )
                }
                .buttonStyle(ScalePressStyle(scale: 0.95))
                .accessibilityLabel("Reset start to current location")
            }

            Button {
                guard appState.travelMode != .transit else {
                    appState.showError("Round trips are available for walking and biking.")
                    return
                }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    appState.roundTripViaDestinationEnabled.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .black))
                    Text("Round trip")
                        .font(.brightMicro.weight(.black))
                        .minimumScaleFactor(0.72)
                }
                .foregroundStyle(
                    appState.roundTripViaDestinationEnabled
                        ? Color.adaptive(light: "#FFFFFF", dark: "#123D2B")
                        : Color.forestGreen
                )
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(
                    appState.roundTripViaDestinationEnabled ? Color.forestGreen : Color.cardBackground,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.forestGreen.opacity(appState.roundTripViaDestinationEnabled ? 0 : 0.22), lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressStyle(scale: 0.95))
            .accessibilityLabel("Toggle round trip route planning")
        }
    }

    private var exploreControlCard: some View {
        let columns = [
            GridItem(.flexible(), spacing: Spacing.sm),
            GridItem(.flexible(), spacing: Spacing.sm)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Choose an explore style")
                    .font(.brightCaption.weight(.bold))
                    .foregroundStyle(Color.labelPrimary)
                Text("Comfort, trails, and loops from BrightMaps routing data.")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                ForEach(ComfortPreference.allCases) { preference in
                    preferenceChip(preference)
                }
            }

            LazyVGrid(columns: columns, spacing: Spacing.sm) {
                ExploreActionButton(
                    icon: "leaf.fill",
                    title: "Comfort",
                    subtitle: "30 min",
                    tint: .forestGreen,
                    isSelected: appState.exploreMode == .comfortCorridors,
                    isLoading: appState.mapLayerLoadingIDs.contains(MapLayerType.comfort.rawValue),
                    action: { appState.loadComfortCorridorsExplore() }
                )
                ExploreActionButton(
                    icon: "figure.walk",
                    title: "Trails",
                    subtitle: "Nearby",
                    tint: .sageGreen,
                    isSelected: appState.exploreMode == .trails,
                    isLoading: appState.mapLayerLoadingIDs.contains(MapLayerType.trails.rawValue),
                    action: { appState.loadTrailDiscoveryExplore() }
                )
                ExploreActionButton(
                    icon: "arrow.triangle.turn.up.right.circle.fill",
                    title: "Loop",
                    subtitle: "\(appState.roundTripDurationMinutes) min",
                    tint: .brightAmber,
                    isSelected: appState.exploreMode == .roundTrip,
                    isLoading: appState.isRouteFetchInProgress && appState.exploreMode == .roundTrip,
                    action: { appState.enterRoundTripExplore() }
                )
                ExploreActionButton(
                    icon: "sparkles",
                    title: "Wander",
                    subtitle: "\(appState.wanderDurationMinutes) min",
                    tint: .lightGreen,
                    isSelected: appState.exploreMode == .wander,
                    isLoading: appState.mapLayerLoadingIDs.contains(MapLayerType.comfort.rawValue) && appState.exploreMode == .wander,
                    action: { appState.enterWanderExplore() }
                )
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.labelTertiary)
                    Text("Explore is available only in BrightMaps' 25 launch cities.")
                        .font(.brightNano)
                        .foregroundStyle(Color.labelSecondary)
                    Button("Choose Home City") {
                        appState.activeSheet = .settings
                    }
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.forestGreen)
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens Settings at the Home City selector")
                }
                .fixedSize(horizontal: false, vertical: true)

                Label(
                    "Shade estimates use tree-canopy datasets; supported launch cities may also include modeled building shadows.",
                    systemImage: "tree.fill"
                )
                .font(.brightNano)
                .foregroundStyle(Color.labelTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Color.brightMapsForest.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 12, x: 0, y: 5)
    }

    @ViewBuilder
    private var exploreResultsPanel: some View {
        if appState.mapMode == .explore {
            switch appState.exploreMode {
            case .comfortCorridors:
                comfortCorridorsPanel
            case .trails:
                trailDiscoveryPanel
            case .roundTrip:
                roundTripConfigurator
            case .wander:
                wanderModePanel
            }
        }
    }

    private var roundTripConfigurator: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            durationChipRow(
                selected: appState.roundTripDurationMinutes,
                options: [20, 30, 45, 60, 90]
            ) { minutes in
                appState.roundTripDurationMinutes = minutes
            }

            primaryExploreButton(
                title: appState.isRouteFetchInProgress ? "Generating loops" : "Generate Loops",
                isLoading: appState.isRouteFetchInProgress
            ) {
                appState.loadRoundTripExploreRoutes(durationMinutes: appState.roundTripDurationMinutes)
            }

            exploreStatusView(retry: {
                appState.loadRoundTripExploreRoutes(durationMinutes: appState.roundTripDurationMinutes)
            })

            if !appState.availableRoutes.isEmpty {
                VStack(spacing: Spacing.sm) {
                    // Use the standard BrightMaps route card so Explore route results
                    // match the route-preview surface exactly.
                    ForEach(Array(appState.availableRoutes.prefix(3).enumerated()), id: \.element.id) { index, route in
                        RouteOptionCard(
                            route: route,
                            index: index,
                            travelMode: appState.travelMode,
                            isLongRunningEnrichment: route.backendRouteID.map { appState.longRunningEnrichmentRouteIDs.contains($0) } ?? false,
                            isSelected: .init(
                                get: { appState.selectedRoute?.id == route.id },
                                set: { _ in selectExploreRoute(route) }
                            ),
                            onSelect: { selectExploreRoute(route) }
                        )
                    }
                }

                if appState.selectedRoute != nil {
                    primaryExploreButton(title: "Navigate", isLoading: false) {
                        appState.startNavigation()
                    }
                }
            }
        }
        .explorePanelStyle()
    }

    private var wanderControls: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Time budget")
                    .font(.label)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.textMuted)
                Spacer()
                Text("\(appState.wanderDurationMinutes) min")
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(appState.wanderDurationMinutes) },
                    set: { appState.wanderDurationMinutes = Int(($0 / 10).rounded()) * 10 }
                ),
                in: 20...120,
                step: 10
            )
            .tint(.brightMapsForest)
        }
        .padding(.top, Spacing.xs)
    }

    private var wanderModePanel: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            wanderControls

            primaryExploreButton(
                title: wanderLoading ? "Finding loops" : "Find Loops",
                isLoading: wanderLoading
            ) {
                appState.loadWanderLoops()
            }

            if let summary = appState.wanderSummary {
                Text(summary)
                    .font(.bodyMedium)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            exploreStatusView(retry: { appState.loadWanderLoops() })

            let loops = comfortFeatures
            if !loops.isEmpty {
                VStack(spacing: Spacing.sm) {
                    ForEach(Array(loops.enumerated()), id: \.element.id) { index, feature in
                        if !feature.isLocked || index == 0 {
                            loopFeatureCard(feature, index: index)
                        }
                    }
                }
            }

            if !FeatureGate.isEnabled(.wanderMode), loops.count > 1 {
                proTeaser(text: "See all \(loops.count) loops with BrightMaps Pro.")
            }
        }
        .explorePanelStyle()
    }

    private var comfortCorridorsPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text("Comfortable nearby")
                    .font(.label)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.textMuted)
                Spacer()
                if comfortLoading {
                    ProgressView().controlSize(.small).tint(.brightMapsForest)
                }
            }

            if comfortLoading && comfortFeatures.isEmpty {
                corridorPlaceholderRow
            } else if !comfortFeatures.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(comfortFeatures.prefix(5)) { feature in
                            comfortCorridorCard(feature)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            exploreStatusView(retry: { appState.loadComfortCorridorsExplore() })

            if let selected = selectedComfortFeature {
                primaryExploreButton(title: "Walk Here", isLoading: false) {
                    routeToFeature(selected, name: selected.displayTitle(fallback: "Comfort corridor"), category: "park")
                }
            }
        }
        .explorePanelStyle()
    }

    private var trailDiscoveryPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                trailFilterChip(title: "All", value: 0)
                trailFilterChip(title: "50%+ shade", value: 50)
                trailFilterChip(title: "70%+ shade", value: 70)
            }

            if trailLoading && trailFeatures.isEmpty {
                loadingInlineMessage("Loading nearby trails...")
            } else if !trailFeatures.isEmpty {
                LazyVStack(spacing: Spacing.sm) {
                    ForEach(Array(trailFeatures.enumerated()), id: \.element.id) { index, feature in
                        trailCard(feature)
                    }
                }
            }

            exploreStatusView(retry: { appState.loadTrailDiscoveryExplore(minShadePercent: appState.trailMinShadePercent) })

            if let selected = selectedTrailFeature {
                primaryExploreButton(title: "Route Here", isLoading: false) {
                    routeToFeature(selected, name: selected.displayTitle(fallback: "Trail"), category: "trail")
                }
            }
        }
        .explorePanelStyle()
    }

    private var comfortFeatures: [MapLayerFeature] {
        appState.mapLayerData[MapLayerType.comfort.rawValue]?.features ?? []
    }

    private var trailFeatures: [MapLayerFeature] {
        // Only named trails (backend already filters; this guards cached/legacy data).
        (appState.mapLayerData[MapLayerType.trails.rawValue]?.features ?? []).filter {
            let name = ($0.properties["name"] ?? "").trimmingCharacters(in: .whitespaces)
            return !name.isEmpty && name.lowercased() != "unnamed trail"
        }
    }

    private var selectedComfortFeature: MapLayerFeature? {
        comfortFeatures.first { $0.id == appState.selectedExploreFeatureID }
    }

    private var selectedTrailFeature: MapLayerFeature? {
        trailFeatures.first { $0.id == appState.selectedExploreFeatureID }
    }

    private var comfortLoading: Bool {
        appState.mapLayerLoadingIDs.contains(MapLayerType.comfort.rawValue) && appState.exploreMode == .comfortCorridors
    }

    private var trailLoading: Bool {
        appState.mapLayerLoadingIDs.contains(MapLayerType.trails.rawValue)
    }

    private var wanderLoading: Bool {
        appState.mapLayerLoadingIDs.contains(MapLayerType.comfort.rawValue) && appState.exploreMode == .wander
    }

    private func durationChipRow(selected: Int, options: [Int], onSelect: @escaping (Int) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(options, id: \.self) { minutes in
                    let isSelected = selected == minutes
                    Button { onSelect(minutes) } label: {
                        Text(durationChipTitle(minutes))
                            .font(.brightCaption.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.textInverse : Color.brightMapsForest)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(isSelected ? Color.brightMapsForest : Color.surfacePrimary, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(Color.brightMapsForest.opacity(isSelected ? 0 : 0.45), lineWidth: 1)
                            )
                    }
                    .buttonStyle(ScalePressStyle(scale: 0.96))
                }
            }
        }
    }

    private func durationChipTitle(_ minutes: Int) -> String {
        switch minutes {
        case 60: return "1 hr"
        case 90: return "1.5 hr"
        default: return "\(minutes) min"
        }
    }

    private func primaryExploreButton(title: String, isLoading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.textInverse)
                }
                Text(title)
                    .font(.buttonPrimary)
                    .foregroundStyle(Color.textInverse)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color.brightMapsForest, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(ScalePressStyle(scale: 0.97))
        .disabled(isLoading)
    }

    @ViewBuilder
    private func exploreStatusView(retry: @escaping () -> Void) -> some View {
        if let message = appState.exploreErrorMessage {
            HStack(alignment: .center, spacing: Spacing.sm) {
                if message.localizedCaseInsensitiveContains("waiting") {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.brightMapsForest)
                }
                Text(message)
                    .font(.bodyRegular)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if message.localizedCaseInsensitiveContains("couldn't") {
                    Button("Retry", action: retry)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.brightMapsForest)
                }
            }
            .padding(12)
            .background(Color.surfacePrimary, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    private func loadingInlineMessage(_ text: String) -> some View {
        HStack(spacing: Spacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(Color.brightMapsForest)
            Text(text)
                .font(.bodyRegular)
                .foregroundStyle(Color.textSecondary)
            Spacer()
        }
        .padding(12)
        .background(Color.surfacePrimary, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var corridorPlaceholderRow: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    RoundedRectangle(cornerRadius: Radius.sm).fill(Color.divider).frame(height: 16)
                    RoundedRectangle(cornerRadius: Radius.sm).fill(Color.divider).frame(width: 120, height: 10)
                    RoundedRectangle(cornerRadius: Radius.sm).fill(Color.divider).frame(height: 6)
                }
                .frame(width: 200)
                .padding(12)
                .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .redacted(reason: .placeholder)
            }
        }
    }

    private func selectExploreRoute(_ route: Route) {
        appState.selectRoute(route, refreshExtras: false)
        appState.selectedExploreFeatureID = route.id.uuidString
        appState.fitBoundsRequest = FitBoundsRequest(coordinates: route.polylineCoords, paddingPts: 80)
    }

    private func comfortCorridorCard(_ feature: MapLayerFeature) -> some View {
        let selected = feature.id == appState.selectedExploreFeatureID
        return exploreResultCard(isSelected: selected) {
            focusFeature(feature)
        } content: {
            exploreResultHeader(
                icon: "leaf.fill",
                title: feature.displayTitle(fallback: "Comfort corridor"),
                subtitle: "Comfortable nearby",
                score: feature.comfortScorePercent,
                isSelected: selected
            )
            ShadeStripView(buckets: shadeBuckets(percent: feature.shadePercent), height: 7)
            exploreMetricRow([
                ("tree.fill", "\(Int(feature.shadePercent.rounded()))% shade", Color.safeGreen),
                ("point.topleft.down.curvedto.point.bottomright.up", feature.distanceLabel, Color.labelSecondary)
            ])
        }
        .frame(width: 226)
    }

    private func trailFilterChip(title: String, value: Double) -> some View {
        let selected = appState.trailMinShadePercent == value
        return Button {
            guard value == 0 || FeatureGate.isEnabled(.trailShadeFilter) else {
                appState.showUpgradePaywall = true
                return
            }
            appState.loadTrailDiscoveryExplore(minShadePercent: value)
        } label: {
            Text(title)
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(selected ? Color.textInverse : Color.brightMapsForest)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(selected ? Color.brightMapsForest : Color.surfacePrimary, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(Color.brightMapsForest.opacity(selected ? 0 : 0.45), lineWidth: 1)
                )
        }
        .buttonStyle(ScalePressStyle(scale: 0.96))
    }

    private func trailCard(_ feature: MapLayerFeature) -> some View {
        let selected = feature.id == appState.selectedExploreFeatureID
        return exploreResultCard(isSelected: selected) {
            focusFeature(feature)
        } content: {
            exploreResultHeader(
                icon: feature.surfaceIcon,
                title: feature.displayTitle(fallback: feature.generatedTrailTitle),
                subtitle: feature.surfaceLabel,
                score: Int(feature.shadePercent.rounded()),
                isSelected: selected
            )
            ShadeStripView(buckets: shadeBuckets(percent: feature.shadePercent), height: 7)
            exploreMetricRow([
                ("tree.fill", "\(Int(feature.shadePercent.rounded()))% shade", Color.safeGreen),
                ("point.topleft.down.curvedto.point.bottomright.up", feature.distanceLabel, Color.labelSecondary)
            ])
        }
    }

    private func loopFeatureCard(_ feature: MapLayerFeature, index: Int) -> some View {
        let selected = feature.id == appState.selectedExploreFeatureID
        return exploreResultCard(isSelected: selected) {
            focusFeature(feature)
            if let route = routeFromLoopFeature(feature, index: index) {
                appState.setAvailableRoutes([route], refreshExtras: false)
            }
        } content: {
            exploreResultHeader(
                icon: "sparkles",
                title: index == 0 ? "Best wander loop" : "Wander loop \(index + 1)",
                subtitle: "Unplanned loop",
                score: feature.comfortScorePercent,
                isSelected: selected
            )
            ShadeStripView(buckets: shadeBuckets(percent: feature.shadePercent), height: 7)
            exploreMetricRow([
                ("clock.fill", feature.durationLabel, Color.brightMapsForest),
                ("point.topleft.down.curvedto.point.bottomright.up", feature.distanceLabel, Color.labelSecondary),
                ("tree.fill", "\(Int(feature.shadePercent.rounded()))% shade", Color.safeGreen)
            ])
        }
    }

    private func exploreResultCard<Content: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        return Button {
            action()
        } label: {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(isSelected ? Color.brightMapsForest : Color.sageGreen.opacity(0.55))
                    .frame(width: 4)

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    content()
                }
                .padding(12)
            }
            .background {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(Color.cardBackground)
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                isSelected ? Color.brightMapsForest.opacity(0.06) : Color.white.opacity(0.02),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(isSelected ? Color.brightMapsForest.opacity(0.52) : Color.labelPrimary.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: isSelected ? Color.brightMapsForest.opacity(0.16) : Color.black.opacity(0.05), radius: isSelected ? 12 : 7, x: 0, y: isSelected ? 5 : 3)
        }
        .buttonStyle(ScalePressStyle(scale: 0.97))
    }

    private func exploreResultHeader(icon: String, title: String, subtitle: String, score: Int?, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.brightMapsForest)
                .frame(width: 28, height: 28)
                .background(Color.brightMapsForest.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.cardTitle)
                    .foregroundStyle(Color.labelPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                Text(subtitle)
                    .font(.captionMedium)
                    .foregroundStyle(Color.labelSecondary)
            }
            Spacer(minLength: Spacing.sm)

            if let score {
                comfortBadge(score: score)
            }
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.brightMapsForest)
            }
        }
    }

    private func exploreMetricRow(_ metrics: [(String, String, Color)]) -> some View {
        HStack(spacing: Spacing.md) {
            ForEach(Array(metrics.enumerated()), id: \.offset) { _, metric in
                exploreMetric(icon: metric.0, text: metric.1, tint: metric.2)
            }
            Spacer(minLength: 0)
        }
    }

    private func exploreMetric(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
    }

    private func comfortBadge(score: Int) -> some View {
        Text("\(score)")
            .font(.brightCaption.weight(.bold))
            .foregroundStyle(Color.textInverse)
            .frame(width: 32, height: 28)
            .background(Color.brightMapsForest, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func proTeaser(text: String) -> some View {
        Button {
            appState.showUpgradePaywall = true
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "lock.fill")
                Text(text)
                Spacer()
                Text("Pro")
                    .font(.brightCaption.weight(.bold))
            }
            .font(.brightCaption)
            .foregroundStyle(Color.textPrimary)
            .padding(12)
            .background(Color.proAccent.opacity(0.18), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(ScalePressStyle(scale: 0.98))
    }

    private func shadeBuckets(percent: Double) -> [Double] {
        let value = max(0, min(1, percent / 100.0))
        return Array(repeating: value, count: 10)
    }

    private func focusFeature(_ feature: MapLayerFeature) {
        appState.selectedExploreFeatureID = feature.id
        let coords = feature.lineCoordinates
        if !coords.isEmpty {
            appState.fitBoundsRequest = FitBoundsRequest(coordinates: coords, paddingPts: 80)
        } else if let center = feature.centerCoordinate {
            appState.cameraPosition = CameraPosition(
                latitude: center.latitude,
                longitude: center.longitude,
                zoom: 15,
                bearing: appState.cameraPosition.bearing,
                viewingAngle: appState.cameraPosition.viewingAngle
            )
        }
    }

    private func routeToFeature(_ feature: MapLayerFeature, name: String, category: String) {
        let destination = feature.centerCoordinate ?? feature.firstCoordinate
        guard let destination else { return }
        let place = Place(
            id: UUID(),
            placeId: nil,
            name: name,
            address: feature.distanceLabel,
            coordinate: destination,
            category: category,
            rating: 0,
            distance: 0,
            isOpen: nil,
            hours: "",
            description: "\(Int(feature.shadePercent.rounded()))% shaded"
        )
        appState.selectedDestination = place
        Task { await appState.fetchRoutes(to: destination) }
    }

    private func routeFromLoopFeature(_ feature: MapLayerFeature, index: Int) -> Route? {
        let coords = feature.lineCoordinates
        guard coords.count >= 2 else { return nil }
        let distanceM = feature.distanceMeters
        var route = Route(
            id: UUID(),
            type: .greenest,
            polylineCoords: coords,
            durationMinutes: feature.durationMinutes,
            distanceMiles: distanceM > 0 ? distanceM / 1609.34 : 0,
            shadeScore: feature.shadePercent,
            aqiScore: 0,
            noiseScore: 0,
            greenScore: Double(feature.comfortScorePercent),
            safetyScore: 75,
            isRecommended: index == 0
        )
        route.name = index == 0 ? "Best wander loop" : "Wander loop \(index + 1)"
        route.routeComfortScore = feature.comfortScorePercent
        route.routeComfortLabel = feature.properties["cpcs_label"]
        route.shadeCertified = feature.shadePercent > 0
        route.shadeDataTier = feature.shadePercent > 0 ? "deterministic" : "unknown"
        return route
    }

    private func preferenceChip(_ preference: ComfortPreference) -> some View {
        let selected = appState.comfortPreference == preference
        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                appState.comfortPreference = preference
            }
        } label: {
            Text(preference.displayName)
                .font(.brightMicro.weight(.bold))
                .foregroundStyle(selected ? .white : Color.forestGreen)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(selected ? Color.forestGreen : Color.forestGreen.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(ScalePressStyle(scale: 0.96))
    }

    private func weatherPill(icon: String, value: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
            Text(value)
                .font(.brightMicro.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.cardBackground, in: Capsule())
    }

    private var savedRoutesRow: some View {
        Button { showSavedRoutes = true } label: {
            HStack(spacing: 12) {
                homeIcon("heart.fill", .forestGreen)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved Routes")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    Text("Routes and places from your profile")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.labelTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
        }
        .buttonStyle(ScalePressStyle(scale: 0.98))
    }

    private func quickLocationRow(_ item: (key: String, label: String, icon: String, tint: Color)) -> some View {
        let location = savedLocation(for: item.key)
        let saved = location?.subtitle ?? ""
        return Button {
            if let location {
                openSavedLocation(location)
            } else {
                openSearch(query: item.label)
            }
        } label: {
            HStack(spacing: 12) {
                homeIcon(item.icon, item.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    Text(saved.isEmpty ? "Set in Profile" : saved)
                        .font(.brightMicro)
                        .foregroundStyle(saved.isEmpty ? Color.labelTertiary : Color.labelSecondary)
                }
                Spacer()
                Image(systemName: saved.isEmpty ? "plus.circle.fill" : "arrow.up.right.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(saved.isEmpty ? Color.labelTertiary : item.tint)
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
        }
        .buttonStyle(ScalePressStyle(scale: 0.98))
    }

    private func savedLocation(for key: String) -> SavedLocation? {
        switch key {
        case "home": return preferences.homeLocation
        case "work": return preferences.workLocation
        case "school": return preferences.schoolLocation
        default: return nil
        }
    }

    private func openSavedLocation(_ location: SavedLocation) {
        let place = Place(
            id: location.id,
            placeId: nil,
            name: location.name,
            address: location.fullAddress.isEmpty ? location.subtitle : location.fullAddress,
            coordinate: location.coordinate,
            category: "saved",
            rating: 0,
            distance: 0,
            isOpen: nil,
            hours: "",
            description: location.subtitle
        )
        openPlace(place)
    }

    private func recentPlaceRow(_ place: Place) -> some View {
        Button { openPlace(place) } label: {
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: place.category, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    Text(place.address.isEmpty ? place.category.capitalized : place.address)
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
                Spacer()
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.labelTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
        }
        .buttonStyle(ScalePressStyle(scale: 0.98))
    }

    private func homeIcon(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .black))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(tint, in: Circle())
            .shadow(color: tint.opacity(0.16), radius: 6, x: 0, y: 3)
    }

    private func uvTint(_ uv: Double) -> Color {
        switch uv {
        case 0..<3: return .safeGreen
        case 3..<6: return .brightAmber
        case 6..<8: return .uvOrange
        default: return .dangerRed
        }
    }
}

private extension View {
    func explorePanelStyle() -> some View {
        self
            .padding(12)
            .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Color.divider, lineWidth: 1)
            )
    }
}

private extension MapLayerFeature {
    var lineCoordinates: [CLLocationCoordinate2D] {
        switch geometry {
        case .lineString(let coords):
            return coords
        case .multiLineString(let lines):
            return lines.flatMap { $0 }
        case .polygon(let rings):
            return rings.first ?? []
        case .multiPolygon(let polygons):
            return polygons.first?.first ?? []
        case .point(let coordinate):
            return [coordinate]
        }
    }

    var firstCoordinate: CLLocationCoordinate2D? {
        lineCoordinates.first
    }

    var centerCoordinate: CLLocationCoordinate2D? {
        let coords = lineCoordinates
        guard !coords.isEmpty else { return nil }
        if coords.count < 3 {
            return coords[coords.count / 2]
        }
        let lat = coords.map(\.latitude).reduce(0, +) / Double(coords.count)
        let lng = coords.map(\.longitude).reduce(0, +) / Double(coords.count)
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    var shadePercent: Double {
        doubleProperty("shade_pct")
            ?? doubleProperty("shade_percent")
            ?? doubleProperty("avg_shade_percent")
            ?? 0
    }

    var comfortScorePercent: Int {
        let raw = doubleProperty("comfort_score")
            ?? doubleProperty("route_comfort_score")
            ?? 0
        let normalized = raw <= 10 ? raw * 10 : raw
        return Int(max(0, min(100, normalized)).rounded())
    }

    var distanceMeters: Double {
        doubleProperty("distance_m") ?? 0
    }

    var distanceLabel: String {
        if let label = properties["distance_label"], !label.isEmpty {
            return label
        }
        let meters = distanceMeters
        guard meters > 0 else { return "Nearby" }
        let miles = meters / 1609.34
        if miles >= 0.2 {
            return String(format: "%.1f mi", miles)
        }
        return "\(Int((meters * 3.28084).rounded())) ft"
    }

    var durationMinutes: Int {
        if let label = properties["duration_label"] {
            let digits = label.split(whereSeparator: { !$0.isNumber }).first
            if let digits, let minutes = Int(digits) {
                return max(1, minutes)
            }
        }
        let meters = distanceMeters
        return meters > 0 ? max(1, Int((meters / 80.0).rounded())) : 1
    }

    var durationLabel: String {
        if let label = properties["duration_label"], !label.isEmpty {
            return label
        }
        return "\(durationMinutes) min"
    }

    var surfaceLabel: String {
        let surface = (properties["surface"] ?? "unknown")
            .replacingOccurrences(of: "_", with: " ")
        return surface.capitalized
    }

    var surfaceIcon: String {
        let surface = (properties["surface"] ?? "").lowercased()
        if surface.contains("concrete") || surface.contains("asphalt") || surface.contains("paved") {
            return "road.lanes"
        }
        if surface.contains("gravel") || surface.contains("dirt") || surface.contains("ground") {
            return "mountain.2.fill"
        }
        return "figure.walk"
    }

    var isLocked: Bool {
        properties["locked"] == "true"
    }

    func displayTitle(fallback: String) -> String {
        if let name = properties["name"], !name.isEmpty, name.lowercased() != "unnamed trail" {
            return name
        }
        for key in ["trail_name", "way_name", "street_name", "road_name", "ref"] {
            if let value = properties[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty,
               !value.localizedCaseInsensitiveContains("unnamed") {
                return value
            }
        }
        if let labels = properties["labels"], labels.contains("Canopy Walk") {
            return "Canopy corridor"
        }
        return fallback
    }

    var generatedTrailTitle: String {
        let surface = surfaceLabel
        if surface.lowercased() != "unknown" {
            return "\(surface) trail"
        }
        if shadePercent >= 60 {
            return "Shaded trail"
        }
        if distanceMeters > 0 {
            return "\(distanceLabel) trail"
        }
        return "Nearby trail"
    }

    private func doubleProperty(_ key: String) -> Double? {
        guard let value = properties[key] else { return nil }
        return Double(value)
    }
}

// MARK: - Supporting Subviews

private struct SectionHeader: View {
    var title: String
    var body: some View {
        HStack(spacing: 7) {
            Rectangle()
                .fill(Color.forestGreen.opacity(0.78))
                .frame(width: 2, height: 14)
                .clipShape(Capsule())
            Text(title.uppercased())
                .font(.brightMicro)
                .tracking(1.2)
                .foregroundStyle(Color.forestGreen.opacity(0.86))
            Spacer()
        }
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, 8)
    }
}

private struct ExploreActionButton: View {
    var icon: String
    var title: String
    var subtitle: String
    var tint: Color
    var isSelected: Bool
    var isLoading: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(isSelected ? tint : tint.opacity(0.86))
                        .frame(width: 22, height: 22)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.brightCaption.weight(.bold))
                        .foregroundStyle(Color.labelPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text(subtitle)
                        .font(.brightMicro.weight(.semibold))
                        .foregroundStyle(Color.labelSecondary)
                        .minimumScaleFactor(0.7)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .padding(.horizontal, 12)
            .background(
                isSelected ? tint.opacity(0.12) : Color.surfacePrimary.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? tint.opacity(0.62) : Color.divider.opacity(0.75), lineWidth: 1)
            )
        }
        .buttonStyle(ScalePressStyle(scale: 0.96))
        .disabled(isLoading)
    }
}

private struct CategoryPillButton: View {
    var label: String
    var category: String
    var action: () -> Void

    private var catColor: Color { PlaceCategoryIcon.color(for: category) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(catColor.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: PlaceCategoryIcon.symbol(for: category))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(catColor)
                }
                Text(label)
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(catColor.opacity(0.3), lineWidth: 0.5)
            )
        }
        .buttonStyle(ScalePressStyle(scale: 0.94))
    }
}

private struct QuickActionChip: View {
    var emoji: String
    var label: String
    var color: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(emoji)
                    .font(.system(size: 14))
                Text(label)
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(color)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct RecentSearchRow: View {
    var place: Place
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: place.category, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .font(.brightSubhead)
                        .foregroundStyle(Color.labelPrimary)
                    Text(place.address)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    if place.distance > 0 {
                        Text(String(format: "%.1f mi", place.distance))
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }
}

private struct FindNearbyCell: View {
    var label: String
    var nearbyType: String
    var action: () -> Void

    private var catColor: Color { PlaceCategoryIcon.color(for: nearbyType) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                // Icon with colored backing circle
                ZStack {
                    Circle()
                        .fill(catColor.opacity(0.18))
                        .frame(width: 44, height: 44)
                    PlaceCategoryIcon(category: nearbyType, size: 28)
                }
                Text(label)
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: false)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 76)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.cardBackground)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(catColor.opacity(0.07))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(catColor.opacity(0.15), lineWidth: 0.5)
            }
            .shadow(color: catColor.opacity(0.1), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(ScalePressStyle(scale: 0.95))
    }
}

// MARK: - ForecastTeaserButton
struct ForecastTeaserButton: View {
    let weatherData: WeatherData
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: weatherData.weatherIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(weatherData.weatherIconColor)
                    .frame(width: 36, height: 36)
                    .background(weatherData.weatherIconColor.opacity(0.12))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Today's Walk Forecast")
                        .font(.brightCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.labelPrimary)
                    Text("\(Int(weatherData.tempF.rounded()))° · UV \(Int(weatherData.uvIndex.rounded()))")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.labelTertiary)
            }
            .padding(12)
            .background(Color.cardBackground)
            .background(Color.forestGreen.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Color.safeGreen.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(ScalePressStyle())
    }
}

#Preview {
    HomeSheetContentView()
        .environmentObject(AppState())
        .environmentObject(UserPreferences())
        .environmentObject(TripLogStore())
        .background(Color.sheetBackground)
}
