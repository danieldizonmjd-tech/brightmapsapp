import SwiftUI

struct RouteCardMetrics {
    let displayDuration: String
    let displayDistance: String
    let elevationGain: Int
    let elevationLoss: Int
    let cpcsScore: Double
    let shadePercent: Double
    let sparklinePoints: [Double]
    let estimatedCalories: Int?
    let estimatedSteps: Int?

    static func make(
        for route: Route,
        travelMode: TravelMode = .walking,
        bikeAssistMode: BikeAssistMode = .pedal,
        healthProfile: RouteHealthProfile = .fallback
    ) -> RouteCardMetrics {
        let stride = max(1, Int(ceil(Double(route.elevationProfile.count) / 24.0)))
        let sampled = route.elevationProfile.enumerated().compactMap { index, point in
            index.isMultiple(of: stride) ? point.elevationMeters * 3.28084 : nil
        }
        let healthEstimate = RouteHealthEstimator.estimate(
            route: route,
            travelMode: travelMode,
            bikeAssistMode: bikeAssistMode,
            profile: healthProfile
        )
        return RouteCardMetrics(
            displayDuration: "\(route.durationMinutes) min",
            displayDistance: String(format: "%.1f mi", route.distanceMiles),
            elevationGain: route.elevationGainFt,
            elevationLoss: route.elevationLossFt,
            cpcsScore: route.comfortScore.total,
            shadePercent: route.shadeScore,
            sparklinePoints: Array(sampled.prefix(24)),
            estimatedCalories: healthEstimate.calories,
            estimatedSteps: healthEstimate.steps
        )
    }
}

struct RouteHealthProfile: Equatable {
    var bodyMassKg: Double
    var stepLengthMeters: Double

    static let fallback = RouteHealthProfile(bodyMassKg: 70, stepLengthMeters: 0.74)

    static func loadFromHealthKit() async -> RouteHealthProfile {
        guard await MainActor.run(body: { FeatureGate.healthKitIntegration }) else {
            return .fallback
        }
        var profile = RouteHealthProfile.fallback
        if let mass = await BrightMapsHealthStore.shared.readBodyMassKg(), mass > 25 {
            profile.bodyMassKg = mass
        }
        if let heightCm = await BrightMapsHealthStore.shared.readHeightCm(), heightCm > 90 {
            profile.stepLengthMeters = max(0.45, min(1.05, (heightCm / 100.0) * 0.414))
        }
        return profile
    }
}

private struct RouteHealthEstimate {
    let calories: Int?
    let steps: Int?
}

private enum RouteHealthEstimator {
    static func estimate(
        route: Route,
        travelMode: TravelMode,
        bikeAssistMode: BikeAssistMode,
        profile: RouteHealthProfile
    ) -> RouteHealthEstimate {
        let minutes = max(1, route.durationMinutes)
        let distanceMeters = max(1, route.distanceMiles * Units.metersPerMile)
        let met: Double
        let includesCalories: Bool
        let includesSteps: Bool
        switch travelMode {
        case .walking:
            met = route.elevationGainFt > 120 ? 4.3 : 3.5
            includesCalories = true
            includesSteps = true
        case .bicycling:
            switch bikeAssistMode {
            case .pedal:
                met = 6.8
                includesCalories = true
            case .electric, .scooter:
                met = 0.0
                includesCalories = false
            }
            includesSteps = false
        case .transit:
            met = 2.4
            includesCalories = false
            includesSteps = false
        }
        let calories: Int?
        if includesCalories {
            let kcal = (met * 3.5 * profile.bodyMassKg / 200.0) * Double(minutes)
            let elevationAdjustment: Double
            if travelMode == .walking {
                elevationAdjustment = Double(max(0, route.elevationGainFt)) * 0.012
            } else {
                elevationAdjustment = Double(max(0, route.elevationGainFt)) * 0.004
            }
            calories = max(1, Int((kcal + elevationAdjustment).rounded()))
        } else {
            calories = nil
        }
        let steps = includesSteps
            ? max(1, Int((distanceMeters / max(0.45, profile.stepLengthMeters)).rounded()))
            : nil
        return RouteHealthEstimate(calories: calories, steps: steps)
    }
}

// MARK: - RouteComparisonCard
/// Comfort Scorecard — data-forward route card with consistent color coding.
struct RouteComparisonCard: View {
    let route: ComfortRoute
    var sourceRoute: Route? = nil
    var metrics: RouteCardMetrics? = nil
    let isSelected: Bool
    let onTap: () -> Void
    var onSetDepartureTime: ((Date) -> Void)? = nil
    var revealIndex: Int = 0    // stagger slot for entrance animation

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var logStore: TripLogStore
    @State private var isPressed = false
    @State private var appeared = false
    @State private var showLayerBreakdown = false

    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var routeId: String { route.route_id }
    private var routeUUID: UUID? { UUID(uuidString: routeId) ?? sourceRoute?.id }
    private var isFavorited: Bool {
        appState.favoriteRouteIds.contains(routeId)
            || routeUUID.map { id in logStore.savedRoutes.contains { $0.id == id } } == true
    }

    private var canUseAccountRouteActions: Bool {
        FeatureGate.isEnabled(.savedRoutes) && appState.isSignedIn
    }

    private func toggleFavorite() {
        guard canUseAccountRouteActions else {
            PaywallCoordinator.shared.present()
            return
        }
        if isFavorited {
            appState.favoriteRouteIds.remove(routeId)
            if let routeUUID {
                logStore.deleteRoute(id: routeUUID)
            }
            if appState.isSignedIn, let backendRouteId = Int(routeId) {
                Task { try? await BrightMapsAPI.removeFavoriteRoute(routeId: backendRouteId, token: appState.sessionToken) }
            }
        } else {
            appState.favoriteRouteIds.insert(routeId)
            saveRouteToProfile()
            if appState.isSignedIn {
                Task {
                    let origin = appState.customOrigin?.name ?? "Origin"
                    let dest = appState.selectedDestination?.name ?? "Destination"
                    try? await BrightMapsAPI.addFavoriteRoute(
                        routeId: routeId,
                        name: "\(origin) → \(dest)",
                        origin: origin,
                        destination: dest,
                        distanceM: Double(route.analytics.distance_m),
                        durationMinutes: route.analytics.duration_minutes,
                        shadePct: Double(route.analytics.avg_shade_score * 100),
                        comfortScore: Double(route.analytics.avg_comfort_score),
                        token: appState.sessionToken
                    )
                }
            }
        }
    }

    private func saveRouteToProfile() {
        guard let sourceRoute else { return }
        let origin = appState.customOrigin?.name ?? "Origin"
        let destination = appState.selectedDestination?.name ?? "Destination"
        let saved = SavedRoute(
            id: sourceRoute.id,
            name: sourceRoute.displayName(for: appState.travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting)),
            originName: origin,
            destinationName: destination,
            distanceMiles: sourceRoute.distanceMiles,
            estimatedMinutes: sourceRoute.durationMinutes,
            shadePercent: FeatureGate.isEnabled(.shadeRouting) && sourceRoute.shouldShowShadeFeatures ? sourceRoute.shadeScore : 0,
            canopyPercent: FeatureGate.isEnabled(.shadeRouting) && sourceRoute.shouldShowShadeFeatures ? sourceRoute.greenScore : 0,
            gradeLabel: sourceRoute.elevationGainFt > 120 ? "some hills" : "mostly flat",
            preferenceUsed: appState.travelMode == .bicycling ? appState.bikeAssistMode.displayName.lowercased() : "comfort",
            isFavorite: true,
            encodedPolyline: GooglePolylineEncoder.encode(sourceRoute.polylineCoords),
            transportMode: appState.travelMode.rawValue,
            tags: savedRouteTags(for: sourceRoute)
        )
        logStore.saveRoute(saved)
    }

    private func savedRouteTags(for route: Route) -> [String] {
        var tags: [String] = []
        if FeatureGate.isEnabled(.shadeRouting), route.shouldShowShadeFeatures, route.shadeScore >= 55 { tags.append("shaded") }
        if route.safetyDataAvailable && route.safetyScore >= 70 { tags.append("quiet") }
        if route.elevationGainFt <= 30 { tags.append("flat") }
        if appState.travelMode == .bicycling { tags.append(appState.bikeAssistMode.displayName.lowercased()) }
        return Array(tags.prefix(3))
    }

    private var accentColor: Color {
        route.is_recommended ? .forestGreen : .skyBlue
    }

    private var topBadge: String? {
        guard let reason = route.recommendation_reason else { return nil }
        // recommendation_reason is set from the route's request-intent type
        // (e.g. `.shadiest` -> "Most Shade"), not from measured outcome —
        // those can diverge. Don't show a shade superlative unless this route
        // is actually the most-shaded option in the current result set.
        if reason.localizedCaseInsensitiveContains("shade"),
           let sourceRoute, !isMostShadedOption(sourceRoute) {
            return nil
        }
        return reason
    }

    private var shadePercent: Int {
        guard FeatureGate.isEnabled(.shadeRouting) else { return 0 }
        if sourceRoute?.shouldShowShadeFeatures == true {
            if let score = sourceRoute?.shadeScore, score > 0 {
                return Int(score.rounded())
            }
            if let summaryPercent = sourceRoute?.shadeSummary?.shadePercentage, summaryPercent > 0 {
                return summaryPercent
            }
            if !route.analytics.shade_timeline.isEmpty {
                let average = route.analytics.shade_timeline
                    .map { Double($0.shade) }
                    .reduce(0, +) / Double(route.analytics.shade_timeline.count)
                return Int((average * 100).rounded())
            }
        }
        return Int((route.analytics.avg_shade_score * 100).rounded())
    }

    private var hasRouteShadeData: Bool {
        guard FeatureGate.isEnabled(.shadeRouting) else { return false }
        let sourceHasShadeData = sourceRoute?.shouldShowShadeFeatures == true
            && (sourceRoute?.shadeCertified == true
                || sourceRoute?.shadeSummary?.hasData == true
                || sourceRoute?.shadeSummary?.canopyAvailable == true
                || sourceRoute?.shadeSummary?.shadowAvailable == true
                || (sourceRoute?.shadeScore ?? 0) > 0
                || !(sourceRoute?.shadeSegments.isEmpty ?? true))
        let analyticsHasShadeData = sourceRoute?.shouldShowShadeFeatures == true
            && (route.analytics.shade_certified
                || !route.analytics.shade_timeline.isEmpty
                || route.analytics.avg_shade_score > 0
                || route.analytics.canopy_available
                || route.analytics.shadow_available
                || sourceRoute?.shadeSummary?.hasData == true)
        return sourceHasShadeData || analyticsHasShadeData
    }

    private var shadeSummaryLabel: String {
        if shadeLoading { return "Shade loading" }
        return "\(shadePercent)% shaded"
    }

    private var shadeNarrativeText: String? {
        let candidates = [
            sourceRoute?.shadeSummary?.shadeNarrative,
            route.analytics.shade_summary_narrative,
            sourceRoute?.shadeSummary?.shadeLabel,
            route.analytics.shade_summary_label,
            sourceRoute?.shadeSummary?.dominantShadeLabel,
            route.analytics.dominant_shade_label,
            route.analytics.shade_data_label
        ]

        for candidate in candidates {
            guard let text = cleanedShadeDescription(candidate),
                  text != shadeSummaryLabel else {
                continue
            }
            return text
        }

        // `canopyAvailable`/`shadowAvailable` only mean that some data of that
        // kind exists for this route — not that it's the DOMINANT source. A
        // mostly-building-shade route can still have a sliver of canopy data,
        // which used to make it claim "Tree canopy shade" here. Use the
        // server's actual dominant-source classification instead.
        switch dominantShadeType {
        case .tree, .national:
            return "Tree canopy shade along this route"
        case .building:
            return "Building shade along this route"
        case .combined, .mixed:
            return "A mix of tree canopy and building shade"
        default:
            return shadeLevelDescription
        }
    }

    private var dominantShadeType: ShadeType? {
        sourceRoute?.shadeSummary?.dominantShadeType
    }

    /// Always-present, plain-language shade summary derived from the percentage, so
    /// every route card shows a description under the tree icon + "% shaded" even
    /// when the backend returns no narrative text. Names the actual dominant
    /// shade source instead of assuming tree canopy.
    private var shadeLevelDescription: String? {
        guard !shadeLoading else { return nil }
        let sourceDescriptor: String
        switch dominantShadeType {
        case .tree, .national: sourceDescriptor = "tree cover"
        case .building:        sourceDescriptor = "building shade"
        case .combined, .mixed: sourceDescriptor = "tree and building shade"
        default:                sourceDescriptor = "shade"
        }
        switch shadePercent {
        case 60...:   return "Mostly shaded — strong \(sourceDescriptor) along the way"
        case 35..<60: return "A balanced mix of shade and open sun"
        case 15..<35: return "Some shade, with sunnier stretches"
        default:      return "Mostly open — little shade on this route"
        }
    }

    private func cleanedShadeDescription(_ raw: String?) -> String? {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text,
              !text.isEmpty,
              !text.localizedCaseInsensitiveContains("not available"),
              !text.localizedCaseInsensitiveContains("unavailable"),
              !text.localizedCaseInsensitiveContains("limited shade"),
              !text.localizedCaseInsensitiveContains("low shade coverage"),
              !text.localizedCaseInsensitiveContains("shade loading") else {
            return nil
        }
        if text.range(of: #"^\d+% shaded$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return nil
        }
        return text
    }

    private var shadeDominantHex: String {
        sourceRoute?.shadeSummary?.shadeColorHex
            ?? route.analytics.shade_color_hex
            ?? "#2D6A4F"
    }

    private var shadeDominantType: ShadeType {
        if let type = sourceRoute?.shadeSummary?.dominantShadeType {
            return type
        }
        return ShadeType.from(route.analytics.dominant_shade_type)
    }

    /// Filled SF Symbol matching the dominant shade source, so the icon next
    /// to the shade % actually reflects what's being shown instead of always
    /// looking like tree canopy. Combined/mixed is handled separately by
    /// shadeDominantIconView (tree + building side by side, not a single
    /// generic sun/cloud icon that doesn't say "both sources").
    private var shadeDominantIconName: String {
        switch shadeDominantType {
        case .building: return "building.2.fill"
        case .combined, .mixed: return "tree.fill"
        case .tree, .national: return "tree.fill"
        case .night: return "moon.stars.fill"
        case .exposed, .unknown: return "sun.max.fill"
        }
    }

    @ViewBuilder
    private var shadeDominantIconView: some View {
        if shadeDominantType == .combined || shadeDominantType == .mixed {
            HStack(spacing: 1) {
                Image(systemName: "tree.fill")
                    .font(.system(size: 10, weight: .black))
                Image(systemName: "building.2.fill")
                    .font(.system(size: 10, weight: .black))
            }
            .foregroundStyle(Color(hex: shadeDominantHex))
            .frame(width: 15, height: 15)
            .padding(.top, 2)
        } else {
            Image(systemName: shadeDominantIconName)
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(Color(hex: shadeDominantHex))
                .frame(width: 15, height: 15)
                .padding(.top, 2)
        }
    }

    /// Was a static "tree-canopy data" claim regardless of the actual
    /// dominant source — wrong for building-shade-heavy routes (e.g. dense
    /// NYC/Chicago corridors, which are frequently building-dominant).
    private var shadeSourceDescriptionText: String {
        switch shadeDominantType {
        case .building:
            return "Shade estimates are sourced primarily from building shadow data."
        case .combined, .mixed:
            return "Shade estimates combine tree canopy and building shadow data."
        case .tree, .national:
            return "Shade estimates are sourced primarily from tree-canopy data."
        case .night:
            return "It's nighttime, so the entire route is shaded — no sun exposure risk."
        case .exposed, .unknown:
            return "Shade estimates are sourced from available tree-canopy and building data."
        }
    }

    private var shadeDisclaimerText: String? {
        let canopyAvailable = sourceRoute?.shadeSummary?.canopyAvailable ?? route.analytics.canopy_available
        let shadowAvailable = sourceRoute?.shadeSummary?.shadowAvailable ?? route.analytics.shadow_available
        if shadeLoading { return "Loading shade data" }
        if !canopyAvailable && shadowAvailable { return "Building shade only" }
        return nil
    }

    private var shadeLoading: Bool {
        guard FeatureGate.isEnabled(.shadeRouting) else { return false }
        guard let sourceRoute else { return false }
        return routeEnrichmentIsActivelyLoading(sourceRoute)
            && sourceRoute.shouldShowShadeFeatures
            && !hasRouteShadeData
    }

    private var elevationGainFt: Int {
        let profileGain = route.analytics.elevation_profile.last.map { Int($0.cumulativeGainFeet.rounded()) } ?? 0
        return max(route.analytics.elevation_gain_ft, metrics?.elevationGain ?? sourceRoute?.elevationGainFt ?? 0, profileGain)
    }

    private var elevationLossFt: Int {
        max(route.analytics.elevation_loss_ft, metrics?.elevationLoss ?? sourceRoute?.elevationLossFt ?? 0, profileElevationLossFt)
    }

    private var metricsPending: Bool {
        guard FeatureGate.isEnabled(.routeComfortScoreBreakdown) else { return false }
        guard let sourceRoute,
              routeEnrichmentIsActivelyLoading(sourceRoute) else { return false }
        return !hasLoadedElevation
    }

    private var hasLoadedElevation: Bool {
        if sourceRoute?.enrichmentState == .complete { return true }
        return route.analytics.elevation_profile.count >= 2
            || (sourceRoute?.elevationProfile.count ?? 0) >= 2
            || elevationGainFt > 0
            || elevationLossFt > 0
    }

    private var profileElevationLossFt: Int {
        let profile = route.analytics.elevation_profile
        guard profile.count >= 2 else { return 0 }
        var loss: Float = 0
        var previous = profile[0].elevationFeet
        for point in profile.dropFirst() {
            loss += max(0, previous - point.elevationFeet)
            previous = point.elevationFeet
        }
        return Int(loss.rounded())
    }

    private var microclimatePercent: Int {
        Int(route.analytics.microclimate_score.rounded())
    }

    private var coolCorridorPercent: Int {
        Int(route.analytics.cool_corridor_percent.rounded())
    }

    private var distanceMiles: String {
        String(format: "%.1f mi", Double(route.analytics.distance_m) / Units.metersPerMile)
    }

    private var routeTitle: String {
        if let sourceRoute {
            var title = sourceRoute.generatedTitle(
                for: appState.travelMode,
                allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting)
            )
            // "Canopy Walk" is a claim about TREE-specific shade — only the
            // route with the strongest measured tree/canopy segments may use it.
            if title.localizedCaseInsensitiveContains("Canopy Walk"),
               !isStrongestTreeShadeOption(sourceRoute) {
                title = sourceRoute.type == .shadiest ? "Shade Route" : "Green Walk"
            }
            // "Shade Route" / "Shade-Optimized Walk" claim overall best shade —
            // only the actually most-shaded route in this result set may use
            // it, regardless of which route the backend tagged `.shadiest`
            // when building the request (that tag reflects routing intent,
            // not the measured outcome, and the two can diverge).
            if (title.localizedCaseInsensitiveContains("Shade Route")
                || title.localizedCaseInsensitiveContains("Shade-Optimized")),
               !isMostShadedOption(sourceRoute) {
                title = "Green Walk"
            }
            return title
        }
        return sanitizedComfortRouteName
            ?? (route.is_recommended ? "BrightMaps Pick" : "Route Option")
    }

    private var routeSubtitle: String? {
        sourceRoute?.generatedSubtitle
    }

    private var viaLine: String? {
        guard let names = sourceRoute?.prominentViaNames, !names.isEmpty else { return nil }
        return "VIA " + names.joined(separator: " & ")
    }

    private var sanitizedComfortRouteName: String? {
        guard let name = route.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              !Route.isGenericRouteName(name) else { return nil }
        return name
    }

    private var routeDescriptor: String {
        if let routeSubtitle {
            return fiveWordSummary(routeSubtitle)
        }
        let candidates = [
            route.analytics.best_departure_label,
            route.analytics.warnings.first,
            route.recommendation_reason,
            "Comfort-balanced route"
        ].compactMap { $0 }
        let preferred = candidates.first { !isElevationText($0) && !isRouteTitleNoise($0) }
        return fiveWordSummary(preferred ?? "Comfort-balanced route")
    }

    private var maxGradePercent: Int {
        let analyticsGrade = Double(route.analytics.elevation_profile.map { abs($0.grade) }.max() ?? 0)
        let sourceGrade = sourceRoute?.elevationProfile.map { abs($0.grade) }.max() ?? 0
        return Int(max(analyticsGrade, sourceGrade).rounded())
    }

    private var keyRouteDetail: String {
        if let badge = route.analytics.best_departure_label, !badge.isEmpty {
            return fiveWordSummary(badge)
        }
        if let warning = route.analytics.warnings.first, !warning.isEmpty {
            // The card's elevation stat can be refreshed from a newer profile than
            // the analytics warning. Never surface the stale number embedded in
            // that warning; use the same resolved value shown directly below it.
            if warning.localizedCaseInsensitiveContains("climb") {
                return "Noticeable climb: +\(elevationGainFt) ft"
            }
            return fiveWordSummary(warning)
        }
        if maxGradePercent >= 8 { return "Steep climb ahead" }
        if coolCorridorPercent >= 60 { return "Cooler comfort corridor" }
        return "Balanced comfort route"
    }

    private var directSunMinutes: Int {
        return Int((Double(route.analytics.duration_minutes) * max(0, 1 - Double(route.analytics.avg_shade_score))).rounded())
    }

    private var aqiChipText: String {
        appState.weatherData.aqiValue > 0 ? "AQI \(appState.weatherData.aqiValue)" : "AQI —"
    }

    private var aqiChipColor: Color {
        switch appState.weatherData.aqiValue {
        case 1...50: return .safeGreen
        case 51...100: return .brightAmber
        case 101...500: return .dangerRed
        default: return Color.white.opacity(0.62)
        }
    }

    private var uvChipText: String {
        "UV \(Int(appState.weatherData.uvIndex.rounded()))"
    }

    private var uvChipColor: Color {
        switch appState.weatherData.uvIndex {
        case 0..<3: return .safeGreen
        case 3..<6: return .brightAmber
        default: return .dangerRed
        }
    }

    private var pollenStatText: String {
        guard FeatureGate.isEnabled(.pollenDisplay) else { return "" }
        if let value = normalizedPollenText(sourceRoute?.pollenCategory), !value.isEmpty {
            return value
        }
        if let value = normalizedPollenText(route.analytics.pollen_category), !value.isEmpty {
            return value
        }
        let index = max(sourceRoute?.pollenIndex ?? 0, route.analytics.pollen_index)
        if index > 0 {
            switch index {
            case 4...: return "High"
            case 3: return "Moderate"
            case 1...2: return "Low"
            default: break
            }
        }
        return "Seasonal"
    }

    private func normalizedPollenText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !value.localizedCaseInsensitiveContains("unavailable"),
              !value.localizedCaseInsensitiveContains("checking") else {
            return nil
        }
        var cleaned = value
            .replacingOccurrences(of: "Pollen is ", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " pollen", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Pollen ", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = value }
        return cleaned.capitalized
    }

    private var pollenStatColor: Color {
        let lower = (sourceRoute?.pollenCategory ?? route.analytics.pollen_category).lowercased()
        let index = max(sourceRoute?.pollenIndex ?? 0, route.analytics.pollen_index)
        if lower.contains("very high") || lower.contains("high") { return .brightAmber }
        if lower.contains("moderate") || index >= 3 { return .brightAmber }
        if lower.contains("unavailable") || lower.isEmpty || index == 0 { return Color.white.opacity(0.72) }
        return .electricGreen
    }

    private var caloriesStatText: String {
        guard let calories = metrics?.estimatedCalories else { return "" }
        return "\(calories) cal"
    }

    private var stepsStatText: String {
        guard let steps = metrics?.estimatedSteps else { return "" }
        if steps >= 1000 {
            return String(format: "%.1fk steps", Double(steps) / 1000.0)
        }
        return "\(steps) steps"
    }

    private var routeComfortScoreValue: Int {
        if let score = sourceRoute?.routeComfortScore { return score }
        return Int((route.analytics.avg_comfort_score * 100).rounded())
    }

    private var routeComfortLabelValue: String {
        if let label = sourceRoute?.routeComfortLabel, !label.isEmpty { return label }
        switch routeComfortScoreValue {
        case 85...100: return "Excellent"
        case 70...84: return "Very comfortable"
        case 55...69: return "Comfortable"
        case 40...54: return "Decent"
        case 25...39: return "Challenging"
        default: return "Difficult"
        }
    }

    private var routeComfortNudgeValue: String? {
        let nudge = sourceRoute?.routeComfortNudge?.trimmingCharacters(in: .whitespacesAndNewlines)
        if nudge?.localizedCaseInsensitiveContains("limited shade") == true { return nil }
        if nudge?.localizedCaseInsensitiveContains("low shade coverage") == true { return nil }
        return nudge?.isEmpty == false ? nudge : nil
    }

    private var classificationBadges: [RouteClassification] {
        guard FeatureGate.isEnabled(.routeComfortScoreBreakdown) else { return [] }
        return sourceRoute?.classifications ?? []
    }

    private var classificationLoading: Bool {
        guard let sourceRoute else { return false }
        return routeEnrichmentIsActivelyLoading(sourceRoute) && sourceRoute.classifications.isEmpty
    }

    private func routeEnrichmentIsActivelyLoading(_ route: Route) -> Bool {
        guard route.enrichmentState != .complete,
              route.backendRouteID != nil else { return false }
        return Date().timeIntervalSince(route.analysisUpdatedAt) < 18
    }

    private func isStrongestTreeShadeOption(_ route: Route) -> Bool {
        let current = treeShadeScore(for: route)
        let best = appState.availableRoutes
            .map { treeShadeScore(for: $0) }
            .max() ?? current
        return current >= best - 0.5
    }

    /// Whether this route has the highest overall (source-agnostic) shade
    /// percentage among the currently displayed route options — the actual
    /// measured outcome, not which route the backend generated with
    /// shade-seeking intent.
    private func isMostShadedOption(_ route: Route) -> Bool {
        let current = route.avgShadePercent ?? route.shadeScore
        let best = appState.availableRoutes
            .map { $0.avgShadePercent ?? $0.shadeScore }
            .max() ?? current
        return current >= best - 0.5
    }

    private func treeShadeScore(for route: Route) -> Double {
        let treeTypes: Set<String> = ["tree", "canopy", "combined", "mixed"]
        let treeSegments = route.shadeSegments.filter { segment in
            guard let type = segment.shadeType?.lowercased() else { return false }
            return treeTypes.contains(type)
        }
        if !treeSegments.isEmpty {
            return treeSegments.map(\.shadePercent).reduce(0, +) / Double(treeSegments.count)
        }
        if let summary = route.shadeSummary,
           [.tree, .combined, .mixed].contains(summary.dominantShadeType) {
            return Double(summary.shadePercentage)
        }
        return route.avgShadePercent ?? route.shadeScore
    }

    private var shouldShowDeparturePrompt: Bool {
        guard let sourceRoute,
              appState.departureDate != nil,
              onSetDepartureTime != nil,
              sourceRoute.shouldShowShadeFeatures else {
            return false
        }
        return !sourceRoute.classifications.contains { $0.key == .shadeOptimized }
    }

    var body: some View {
        cardHero
            .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(isSelected ? 0.18 : 0.14), lineWidth: 1)
                if isSelected {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.electricGreen.opacity(0.95), lineWidth: 1.25)
                        .shadow(color: Color.electricGreen.opacity(0.78), radius: 6, x: 0, y: 0)
                        .shadow(color: Color.electricGreen.opacity(0.34), radius: 14, x: 0, y: 0)
                }
            }
        )
        .shadow(
            color: isSelected ? Color.canopyGreen.opacity(0.22) : .black.opacity(0.08),
            radius: isSelected ? 14 : 7, x: 0, y: isSelected ? 7 : 3
        )
        .scaleEffect(isPressed ? 0.975 : (isSelected ? 1.015 : 1.0))
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 10)
        .animation(.spring(response: 0.28, dampingFraction: 0.75), value: isSelected)
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: isPressed)
        .animation(BrightMapsTheme.Anim.reveal.delay(Double(revealIndex) * BrightMapsTheme.Anim.staggerStep), value: appeared)
        .contentShape(Rectangle())
        .onTapGesture {
            haptic.impactOccurred()
            onTap()
        }
        .onAppear {
            haptic.prepare()
            withAnimation { appeared = true }
        }
        .sheet(isPresented: $showLayerBreakdown) {
            LayerBreakdownSheet(layers: sourceRoute?.layerBreakdown ?? [])
                .presentationDetents([.medium])
        }
    }

    private var cardHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        BrightMapsLogoMark(size: 24, glow: false)
                        Text(routeTitle)
                            .font(.brightSmall.weight(.black))
                            .foregroundStyle(Color.electricGreen)
                            .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                        if routeSubtitle == nil {
                            Text(routeDescriptor)
                                .font(.brightNano.weight(.black))
                                .foregroundStyle(Color.white.opacity(0.74))
                                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                        }
                    }

                    if let routeSubtitle {
                        Text(routeSubtitle)
                            .font(.custom("Plus Jakarta Sans", size: 13))
                            .foregroundStyle(Color.white.opacity(0.74))
                            .brightTwoLineFit()
                    }

                    if let viaLine {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("VIA")
                                .font(.brightNano.weight(.black))
                                .foregroundStyle(Color.electricGreen)
                            Text(viaLine.replacingOccurrences(of: "VIA ", with: ""))
                                .font(.brightNano.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.76))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityLabel(viaLine)
                    }

                    HStack(alignment: .center, spacing: 12) {
                        DurationMetricText(minutes: route.analytics.duration_minutes, numberSize: isSelected ? 38 : 34)
                        Spacer(minLength: 0)
                    }

                    Text(keyRouteDetail)
                        .font(.brightSmall.weight(.bold))
                        .foregroundStyle(Color.white.opacity(0.84))
                        .brightTwoLineFit()

                    if let routeComfortNudgeValue {
                        Text(routeComfortNudgeValue)
                            .font(.brightNano.weight(.bold))
                            .foregroundStyle(Color.brightAmber.opacity(0.95))
                            .brightTwoLineFit()
                    }
                }

                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    // CPCS score display disabled pre-launch — accuracy needs
                    // more validation before showing a bare 0-100 number to
                    // users. RouteComfortScoreCircle is still fully built
                    // (see below) and ready to re-enable once verified.
                    // RouteComfortScoreCircle(
                    //     score: routeComfortScoreValue,
                    //     label: routeComfortLabelValue,
                    //     onTap: handleComfortScoreTap
                    // )

                    if !classificationBadges.isEmpty {
                        RouteBadgeIconRow(classifications: classificationBadges, maxVisible: 3)
                    }

                    if classificationLoading || shadeLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.electricGreen)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.14), in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                            .accessibilityLabel("Route data loading")
                    }

                    if canUseAccountRouteActions {
                        Button {
                            toggleFavorite()
                        } label: {
                            Image(systemName: isFavorited ? "heart.fill" : "heart")
                                .font(.system(size: 14, weight: .black))
                                .foregroundStyle(isFavorited ? Color.signalRed : Color.white.opacity(0.82))
                                .frame(width: 32, height: 32)
                                .background(Color.white.opacity(0.14), in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                }
                .frame(width: 104, alignment: .trailing)
                .padding(.trailing, 2)
            }

            selectedStatsRow

            if shouldShowDeparturePrompt, let onSetDepartureTime {
                DepartureTimePrompt(onSetTime: onSetDepartureTime)
                    .padding(.top, 2)
            }

            if hasRouteShadeData || shadeLoading {
                shadeSummaryRow
            }

            if hasPathQualityBadge, let pathQuality = sourceRoute?.pathQuality {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "car.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(pathQuality.label)
                            .font(.brightNano.weight(.semibold))
                    }
                    .foregroundStyle(pathQualityTint(pathQuality.label))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(pathQualityTint(pathQuality.label).opacity(0.16), in: Capsule())

                    StressLevelBar(pathQuality: pathQuality)

                    if FeatureGate.isEnabled(.pathQualityCrossingDetail),
                       let detail = sourceRoute?.pathQuality?.detail,
                       !detail.isEmpty {
                        Text(detail)
                            .font(.brightNano)
                            .foregroundStyle(Color.white.opacity(0.74))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(14)
    }

    private func handleComfortScoreTap() {
        if FeatureGate.isEnabled(.routeComfortScoreBreakdown),
           !(sourceRoute?.layerBreakdown.isEmpty ?? true) {
            showLayerBreakdown = true
        } else {
            PaywallCoordinator.shared.present()
        }
    }

    private var cardSurface: some View {
        ZStack {
            Color.canopyGreen
            Rectangle()
                .fill(Color.black.opacity(isSelected ? 0.03 : 0.08))
            Circle()
                .fill(Color.electricGreen.opacity(isSelected ? 0.14 : 0.08))
                .frame(width: 180, height: 180)
                .offset(x: 130, y: -86)
            Circle()
                .fill(Color.pulseBlue.opacity(isSelected ? 0.12 : 0.06))
                .frame(width: 150, height: 150)
                .offset(x: -100, y: 82)
        }
    }

    private var selectedStatsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                routeStat(icon: "point.topleft.down.curvedto.point.bottomright.up", title: "Distance", value: distanceMiles, tint: .aquaBlue)
                ADAIndicator(
                    isAccessible: sourceRoute?.adaAccessible ?? false,
                    dataComplete: sourceRoute?.adaDataComplete ?? false
                )
                if hasLoadedElevation {
                    routeStat(icon: "arrow.up.right", title: "Elevation gain", value: "+\(elevationGainFt) ft", tint: .brightAmber)
                }
                if hasLoadedElevation {
                    routeStat(icon: "arrow.down.right", title: "Elevation loss", value: "-\(elevationLossFt) ft", tint: .pulseBlue, isLoading: metricsPending)
                    routeStat(icon: "angle", title: "Max grade", value: "\(maxGradePercent)%", tint: .signalRed, isLoading: metricsPending)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                if !caloriesStatText.isEmpty {
                    routeStat(icon: "flame.fill", title: "Calories", value: caloriesStatText, tint: .brightAmber)
                }
                if !stepsStatText.isEmpty {
                    routeStat(icon: "figure.walk", title: "Steps", value: stepsStatText, tint: .electricGreen)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let restStopSummaryText {
                HStack(spacing: 7) {
                    Image(systemName: "toilet")
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(Color(hex: "#A8D5BA"))
                    Text(restStopSummaryText)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#A8D5BA"))
                        .brightSingleLineFit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shadeSummaryRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                if shadeLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.electricGreen)
                        .frame(width: 15, height: 15)
                        .padding(.top, 2)
                } else {
                    shadeDominantIconView
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(shadeSummaryLabel)
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .brightSingleLineFit()
                    if let shadeNarrativeText {
                        Text(shadeNarrativeText)
                            .font(.brightNano.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.74))
                            .brightTwoLineFit()
                    }
                    if let shadeDisclaimerText {
                        Text(shadeDisclaimerText)
                            .font(.brightNano.weight(.bold))
                            .foregroundStyle(Color.brightAmber.opacity(0.9))
                    }
                    Text(shadeSourceDescriptionText)
                        .font(.brightNano.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                }

                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([shadeSummaryLabel, shadeNarrativeText].compactMap { $0 }.joined(separator: ". "))
    }

    private var restStopSummaryText: String? {
        guard appState.restStopsEnabled,
              sourceRoute?.id == appState.selectedRoute?.id,
              let response = appState.restStopResponse else { return nil }
        let count = response.foundStops.count
        guard count > 0 else { return nil }
        let noun = count == 1 ? "rest stop" : "rest stops"
        return "\(count) \(noun) · \(response.stopAddedTimeLabel)"
    }

    private func routeStat(icon: String, title: String, value: String, tint: Color, isLoading: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .black))
                .foregroundStyle(tint)
                .frame(width: 15, height: 15)
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(Color.electricGreen)
                    .frame(width: 18, height: 18)
            } else {
                Text(value)
                    .font(.brightCaption.weight(.black))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .monospacedDigit()
                    .brightSingleLineFit(minimumScale: BrightTextScale.dense)
            }
        }
        .accessibilityLabel("\(title), \(value)")
    }

    private func fiveWordSummary(_ text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "Google AQI:", with: "Clean air:")
            .replacingOccurrences(of: "•", with: " ")
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "+\(elevationGainFt) ft", with: "")
        let words = cleaned.split(separator: " ").prefix(5)
        return words.joined(separator: " ")
    }

    private func isElevationText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("elevation") || lower.contains("gain") || lower.contains("climb")
    }

    private func isRouteTitleNoise(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("shade data unavailable")
            || lower.contains("unavailable")
            || lower.contains("pending")
    }

    private var longestUnshadedText: String {
        guard let meters = route.analytics.longest_unshaded_stretch_m else { return "tracked" }
        if meters >= 1000 {
            return String(format: "%.1f km", Double(meters) / 1000)
        }
        return "\(Int(meters.rounded()))m"
    }

    // MARK: - Accent Bar (top colored stripe)
    private var accentBar: some View {
        LinearGradient(
            colors: [accentColor, accentColor.opacity(0.4), Color.clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 4)
        .clipShape(UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 16, bottomLeading: 0, bottomTrailing: 0, topTrailing: 16),
            style: .continuous
        ))
        .opacity(isSelected ? 1.0 : 0.6)
    }

    // MARK: - Header Row
    private var headerRow: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(route.analytics.duration_minutes.formattedDuration)
                .font(.brightTurnLabel)
                .foregroundStyle(Color.labelPrimary)

            Text("·")
                .foregroundStyle(Color.labelTertiary)
                .font(.brightLabel)

            let miles = Double(route.analytics.distance_m) / Units.metersPerMile
            Text(String(format: "%.1f mi", miles))
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)

            Spacer()

            if let badge = topBadge {
                Text(badge.uppercased())
                    .font(.brightNano.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.12), in: Capsule())
            }

            if canUseAccountRouteActions {
                Button {
                    toggleFavorite()
                } label: {
                    Image(systemName: isFavorited ? "heart.fill" : "heart")
                        .font(.brightSmall.weight(.semibold))
                        .foregroundStyle(isFavorited ? Color.dangerRed : Color.labelTertiary)
                        .frame(width: 30, height: 30)
                        .background(isFavorited ? Color.dangerRed.opacity(0.1) : Color.clear)
                        .clipShape(Circle())
                        .animation(.spring(response: 0.3), value: isFavorited)
                }
                .buttonStyle(.plain)
            }

            GradeBadge(grade: route.analytics.grade)
        }
    }

    /// True when the backend returned a scored path_quality for this route —
    /// gates the contextual badge row's outer `if` so the traffic-stress chip
    /// still renders even when none of the other contextual conditions do.
    private var hasPathQualityBadge: Bool {
        sourceRoute?.pathQuality?.score != nil
    }

    /// Purely string-based tint from the server's own label text — never
    /// derived from the raw score (CLAUDE.md §3.1).
    private func pathQualityTint(_ label: String) -> Color {
        let lower = label.lowercased()
        if lower.contains("quiet") || lower.contains("calm") { return .safeGreen }
        if lower.contains("busy") || lower.contains("high") || lower.contains("stress") { return .dangerRed }
        return .brightAmber
    }

    // MARK: - Contextual Badge Row (Parts 4b, 4c, 4d)
    @ViewBuilder
    private var contextualBadgeRow: some View {
        let uvIndex = appState.weatherData.uvIndex
        let skinType = appState.skinType
        let isNight = appState.isNightMode

        let safetyScore = Double(route.analytics.avg_safety_score)
        let hasSafetyData = route.analytics.safety_data_available
        let isWellLit = safetyScore > 0.65

        let showWellLit = hasSafetyData && isNight && isWellLit
        let showUVRisk = uvIndex >= 6

        if showWellLit || showUVRisk || route.analytics.air_quality_source == "google_air_quality" || hasPathQualityBadge {
            VStack(alignment: .leading, spacing: 6) {
                // Traffic stress (PQS) — free tier, no FeatureGate check. Omit
                // entirely when score is nil rather than badge an unverified
                // route (CLAUDE.md §3.1: labels only, never a raw number).
                if let pathQuality = sourceRoute?.pathQuality, pathQuality.score != nil {
                    ContextualBadge(icon: "car.fill", text: pathQuality.label, tint: pathQualityTint(pathQuality.label))
                }

                // Pro-gated crossing detail — the fuller sentence (e.g. "Crosses
                // Peachtree St at an unmarked crossing.") below the free-tier
                // traffic-stress badge above.
                if FeatureGate.isEnabled(.pathQualityCrossingDetail), let detail = sourceRoute?.pathQuality?.detail, sourceRoute?.pathQuality?.score != nil {
                    Text(detail)
                        .font(.brightNano)
                        .foregroundStyle(Color.labelSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if showUVRisk {
                    // UV personal risk (Part 4b) — use shade score as proxy for this ComfortRoute
                    let shadeProtection = Double(route.analytics.avg_shade_score)
                    let burnCap = skinType.burnMinutes(uvIndex: uvIndex)
                    let directSunMin = Int((Double(route.analytics.duration_minutes) * max(0, 1 - shadeProtection)).rounded())
                    let uvText = route.analytics.shade_certified
                        ? (
                            directSunMin <= 1
                                ? "UV: under 1 min direct sun · well within your safe window"
                                : directSunMin < burnCap
                                    ? "UV: ~\(directSunMin) min direct sun · Type \(skinType.rawValue) skin safe to ~\(burnCap) min"
                                    : "UV: ~\(directSunMin) min sun · near your ~\(burnCap)-min burn limit (Type \(skinType.rawValue))"
                        )
                        : "UV: shade is not certified here · plan for full sun exposure"
                    ContextualBadge(icon: "sun.max.fill", text: uvText, tint: Color(hex: "E09B43"))
                }

                if route.analytics.air_quality_source == "google_air_quality" {
                    ContextualBadge(icon: "wind", text: "Google AQI: \(route.analytics.air_quality_label)", tint: Color.skyBlue)
                }

                if showWellLit {
                    ContextualBadge(icon: "moon.stars.fill", text: "Well-lit route — good for night walking", tint: Color(hex: "8B9CF0"))
                }
            }
        }
    }

    // MARK: - Summary Line
    @ViewBuilder
    private var summaryLine: some View {
        let topHighlight = route.analytics.highlights.first
        let topWarning = route.analytics.warnings.first

        if topHighlight != nil || topWarning != nil {
            HStack(spacing: 8) {
                if let h = topHighlight {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.safeGreen)
                        Text(h)
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }

                if topHighlight != nil && topWarning != nil {
                    Text("·")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelTertiary)
                }

                if let w = topWarning {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.warningAmber)
                        Text(w)
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Card Background
    @ViewBuilder
    private var cardBackground: some View {
        ZStack {
            Rectangle().fill(Color.cardBackground)
            LinearGradient(
                colors: [
                    isSelected ? accentColor.opacity(0.04) : Color.white.opacity(0.03),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct RouteComfortScoreCircle: View {
    let score: Int
    let label: String
    let onTap: () -> Void

    @State private var progress: CGFloat = 0

    private var normalized: CGFloat {
        max(0, min(1, CGFloat(score) / 100))
    }

    private var scoreColor: Color {
        switch score {
        case 85...100: return Color(hex: "#0F6E56")
        case 70...84: return Color(hex: "#5A9E87")
        case 55...69: return Color(hex: "#D4A843")
        case 40...54: return Color(hex: "#BA7517")
        default: return Color(hex: "#C0392B")
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.13))
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            AngularGradient(
                                colors: [scoreColor.opacity(0.65), scoreColor, Color.white.opacity(0.85), scoreColor],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(score)")
                        .font(.custom("Fraunces", size: 20).weight(.bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.spring(duration: 0.5), value: score)
                }
                .frame(width: 54, height: 54)
                .shadow(color: scoreColor.opacity(0.28), radius: 10, x: 0, y: 4)

                Text(label)
                    .font(.brightNano.weight(.black))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .brightSingleLineFit(minimumScale: BrightTextScale.dense)
                    .frame(width: 68)
            }
            .accessibilityLabel("Comfort score \(score), \(label)")
        }
        .buttonStyle(.plain)
        .onAppear {
            progress = 0
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82).delay(0.08)) {
                progress = normalized
            }
        }
        .onChange(of: score) { _, _ in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                progress = normalized
            }
        }
    }
}

// MARK: - StressLevelBar (dark-hero)
/// Dark-hero PQS twin of `RouteOptionCard`'s `ShadeCoverageBar`, restyled
/// for `cardHero`'s `Color.canopyGreen` background — same icon-bar-icon +
/// label-row shape, using the `Color.white.opacity(...)` track/text
/// conventions already established in this hero (see
/// `RouteComfortScoreCircle` above for the 0.13/0.18 track precedent).
/// Kept as its own copy rather than shared with `RouteOptionCard`'s
/// file-private version since the two cards already use entirely different
/// color-token systems for the same data (light card vs. dark hero — see
/// this file's `shadeSummaryRow` vs. `RouteOptionCard`'s `ShadeCoverageBar`
/// for the same split on the shade side).
private struct StressLevelBar: View {
    var pathQuality: RoutePathQuality

    @State private var animatedFraction: CGFloat = 0

    /// Bar fill length — purely string-based from the server's label text,
    /// never the raw score (CLAUDE.md §3.1), mirroring pathQualityTint(_:)'s
    /// own label-based approach. Bands mirror the PQS label tiers (spec
    /// §4.4: Quiet route / Mostly calm streets / Some busy stretches / Busy
    /// roads); each fraction is a representative midpoint of its tier, not
    /// a decoded number.
    private var labelFraction: CGFloat {
        let lower = pathQuality.label.lowercased()
        if lower.contains("quiet") { return 0.92 }
        if lower.contains("calm") { return 0.67 }
        if lower.contains("some busy") || lower.contains("stretches") { return 0.45 }
        if lower.contains("busy") || lower.contains("high") || lower.contains("stress") { return 0.2 }
        return 0.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 0) {
                // Neutral decorative bookend marking the "calm" pole —
                // car.fill (below) stays the only icon carrying live PQS
                // meaning on this card, matching Task 1's badge.
                Image(systemName: "circle.fill")
                    .font(.system(size: 6, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.13))
                            .frame(height: 6)
                        Capsule()
                            .fill(LinearGradient(
                                colors: [pathQualityTint(pathQuality.label).opacity(0.8), pathQualityTint(pathQuality.label)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                            .frame(width: geo.size.width * animatedFraction, height: 6)
                            .animation(.spring(response: 0.7, dampingFraction: 0.8), value: animatedFraction)
                    }
                }
                .frame(height: 6)
                Image(systemName: "car.fill")
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(pathQualityTint(pathQuality.label))
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
            }
            HStack {
                Text(pathQuality.label)
                    .font(.brightNano.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.74))
                Spacer()
            }
        }
        .onAppear { animatedFraction = labelFraction }
        .onChange(of: pathQuality.label) { _, _ in
            animatedFraction = labelFraction
        }
    }

    /// Mirrors `RouteComparisonCard.pathQualityTint(_:)` — purely
    /// string-based tint from the server's own label text, never derived
    /// from the raw score (CLAUDE.md §3.1).
    private func pathQualityTint(_ label: String) -> Color {
        let lower = label.lowercased()
        if lower.contains("quiet") || lower.contains("calm") { return .safeGreen }
        if lower.contains("busy") || lower.contains("high") || lower.contains("stress") { return .dangerRed }
        return .brightAmber
    }
}

struct DurationMetricText: View {
    let minutes: Int
    var numberSize: CGFloat
    var unitScale: CGFloat = 0.58
    var color: Color = .white

    private var hours: Int { max(0, minutes) / 60 }
    private var remainingMinutes: Int { max(0, minutes) % 60 }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            if hours > 0 {
                metricNumber("\(hours)")
                metricUnit("h")
                if remainingMinutes > 0 {
                    metricNumber("\(remainingMinutes)")
                    metricUnit("min")
                }
            } else {
                metricNumber("\(max(1, minutes))")
                metricUnit("min")
            }
        }
        .foregroundStyle(color)
        .monospacedDigit()
        .contentTransition(.numericText())
        .brightSingleLineFit(minimumScale: BrightTextScale.compact)
    }

    private func metricNumber(_ text: String) -> some View {
        Text(text)
            .font(.custom("Fraunces", size: numberSize).weight(.black))
    }

    private func metricUnit(_ text: String) -> some View {
        Text(text)
            .font(.custom("Fraunces", size: numberSize * max(unitScale, 0.72)).weight(.regular))
    }
}

private struct RouteCardWalkOverview: View {
    let elevationProfile: [ComfortElevationPoint]
    let shadeTimeline: [ShadeTimepoint]
    let averageShadeScore: Float
    let shadeCertified: Bool
    let elevationGainFt: Int
    let accent: Color

    private var hasProfile: Bool { elevationProfile.count >= 2 }
    private var minElevationFt: Int { Int((elevationProfile.map(\.elevationFeet).min() ?? 0).rounded()) }
    private var maxElevationFt: Int { Int((elevationProfile.map(\.elevationFeet).max() ?? 0).rounded()) }
    private var elevationRangeFt: Int { hasProfile ? max(0, maxElevationFt - minElevationFt) : 0 }
    private var maxGradePercent: Int { Int((elevationProfile.map { abs($0.grade) }.max() ?? 0).rounded()) }
    private var shadePercent: Int {
        Int((averageShadeScore * 100).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RouteWalkOverviewGraph(
                profile: elevationProfile,
                shadeTimeline: shadeTimeline,
                averageShadeScore: averageShadeScore,
                shadeCertified: shadeCertified,
                accent: accent
            )
            .frame(height: 112)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .background(Color.canopyGreen.opacity(0.88), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var elevationDivider: some View {
        Rectangle()
            .fill(Color.canopyGreen.opacity(0.14))
            .frame(width: 1, height: 28)
    }

    private func elevationStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(tint)
                .monospacedDigit()
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            Text(title.uppercased())
                .font(.brightNano.weight(.black))
                .tracking(0.9)
                .foregroundStyle(Color.canopyGreen.opacity(0.62))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }
}

private struct RouteWalkOverviewGraph: View {
    let profile: [ComfortElevationPoint]
    let shadeTimeline: [ShadeTimepoint]
    let averageShadeScore: Float
    let shadeCertified: Bool
    let accent: Color

    private var hasProfile: Bool { profile.count >= 2 }
    private var shadeValues: [Float] {
        if !shadeTimeline.isEmpty {
            return shadeTimeline.map(\.shade)
        }
        if shadeCertified || averageShadeScore > 0 {
            return Array(repeating: max(0, min(1, averageShadeScore)), count: 10)
        }
        return []
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.14))

                if shadeValues.isEmpty {
                    shadeRibbon(values: [averageShadeScore], in: size)
                        .opacity(0.45)
                } else {
                    shadeRibbon(values: shadeValues, in: size)
                }

                if hasProfile {
                    let currentY = yPosition(for: profile.first?.elevationFeet ?? 0, in: size)

                    Path { path in
                        path.move(to: CGPoint(x: 10, y: currentY))
                        path.addLine(to: CGPoint(x: size.width - 10, y: currentY))
                    }
                    .stroke(
                        Color.canopyGreen.opacity(0.48),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 5])
                    )

                    elevationPath(in: size)
                        .stroke(Color.black.opacity(0.18), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))

                    elevationPath(in: size)
                        .stroke(accent, style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))

                    ForEach(Array(profile.enumerated()), id: \.offset) { index, point in
                        if index == 0 || index == profile.count - 1 {
                            Circle()
                                .fill(index == 0 ? Color.canopyGreen : accent)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.white.opacity(0.34), lineWidth: 1))
                                .position(pointPosition(index: index, elevation: point.elevationFeet, in: size))
                        }
                    }
                } else {
                    VStack(spacing: 7) {
                        Image(systemName: "mountain.2.fill")
                            .font(.system(size: 18, weight: .bold))
                        Text("Elevation pending")
                            .font(.brightCaption.weight(.black))
                    }
                    .foregroundStyle(Color.canopyGreen.opacity(0.72))
                }

            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func pointPosition(index: Int, elevation: Float, in size: CGSize) -> CGPoint {
        CGPoint(
            x: CGFloat(index) / CGFloat(max(1, profile.count - 1)) * size.width,
            y: yPosition(for: elevation, in: size)
        )
    }

    private func yPosition(for elevation: Float, in size: CGSize) -> CGFloat {
        let values = profile.map(\.elevationFeet)
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? minValue + 1
        let span = max(1, maxValue - minValue)
        let topPadding: CGFloat = 14
        let bottomPadding: CGFloat = 30
        let usableHeight = max(1, size.height - topPadding - bottomPadding)
        return topPadding + (1 - CGFloat((elevation - minValue) / span)) * usableHeight
    }

    private func elevationPath(in size: CGSize) -> Path {
        Path { path in
            for (index, point) in profile.enumerated() {
                let position = pointPosition(index: index, elevation: point.elevationFeet, in: size)
                if index == 0 {
                    path.move(to: position)
                } else {
                    path.addLine(to: position)
                }
            }
        }
    }

    private func shadeRuns(values: [Float]) -> [(start: Int, end: Int, shaded: Bool)] {
        guard !values.isEmpty else { return [] }
        var runs: [(start: Int, end: Int, shaded: Bool)] = []
        var start = 0
        var current = values[0] >= 0.5
        for index in values.indices.dropFirst() {
            let shaded = values[index] >= 0.5
            if shaded != current {
                runs.append((start, index - 1, current))
                start = index
                current = shaded
            }
        }
        runs.append((start, values.count - 1, current))
        return runs
    }

    private func shadeRibbon(values: [Float], in size: CGSize) -> some View {
        let displayValues = values.isEmpty ? [averageShadeScore] : values
        let runs = shadeRuns(values: displayValues)
        let width = max(1, size.width - 24)
        let count = CGFloat(max(1, displayValues.count))

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.black.opacity(0.24))
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                Rectangle()
                    .fill(run.shaded ? Color.safeGreen : Color.signalRed)
                    .opacity(run.shaded ? 0.72 : 0.66)
                    .frame(
                        width: max(2, CGFloat(run.end - run.start + 1) / count * width),
                        height: 12
                    )
                    .offset(x: CGFloat(run.start) / count * width)
            }
        }
        .frame(width: width, height: 12)
        .clipShape(Capsule())
        .position(x: size.width / 2, y: size.height - 24)
    }
}

private struct StripedPendingShade: View {
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 4) {
                ForEach(0..<18, id: \.self) { index in
                    Rectangle()
                        .fill(index.isMultiple(of: 2) ? Color.safeGreen.opacity(0.24) : Color.signalRed.opacity(0.18))
                        .frame(width: max(3, geo.size.width / 28))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct RouteElevationDataStrip: View {
    let elevationProfile: [ComfortElevationPoint]
    let elevationGainFt: Int
    let accent: Color

    private var hasProfile: Bool { elevationProfile.count >= 2 }
    private var minElevationFt: Int { Int((elevationProfile.map(\.elevationFeet).min() ?? 0).rounded()) }
    private var maxElevationFt: Int { Int((elevationProfile.map(\.elevationFeet).max() ?? 0).rounded()) }
    private var elevationRangeFt: Int { hasProfile ? max(0, maxElevationFt - minElevationFt) : 0 }
    private var maxGradePercent: Int { Int((elevationProfile.map { abs($0.grade) }.max() ?? 0).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasProfile {
                RouteElevationSparkline(
                    profile: elevationProfile,
                    accent: accent
                )
                .frame(height: 54)
            }

            HStack(spacing: 0) {
                elevationStat(title: "Gain", value: "+\(elevationGainFt) ft", tint: accent)
                elevationDivider
                elevationStat(title: "Range", value: hasProfile ? "\(elevationRangeFt) ft" : "Pending", tint: .pulseBlue)
                elevationDivider
                elevationStat(title: "Max grade", value: hasProfile ? "\(maxGradePercent)%" : "Pending", tint: .signalRed)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.canopyGreen.opacity(0.12), lineWidth: 1)
        )
    }

    private var elevationDivider: some View {
        Rectangle()
            .fill(Color.canopyGreen.opacity(0.14))
            .frame(width: 1, height: 28)
    }

    private func elevationStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(tint)
                .monospacedDigit()
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            Text(title.uppercased())
                .font(.brightNano.weight(.black))
                .tracking(0.9)
                .foregroundStyle(Color.canopyGreen.opacity(0.62))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
    }
}

private struct RouteElevationSparkline: View {
    let profile: [ComfortElevationPoint]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let points = profile.map(\.elevationFeet)
            let minValue = points.min() ?? 0
            let maxValue = points.max() ?? minValue + 1
            let span = max(1, maxValue - minValue)

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.canopyGreen.opacity(0.055))

                Path { path in
                    for (index, value) in points.enumerated() {
                        let x = CGFloat(index) / CGFloat(max(1, points.count - 1)) * geo.size.width
                        let y = geo.size.height - 6 - CGFloat((value - minValue) / span) * (geo.size.height - 12)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(Color.white.opacity(0.96), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))

                Path { path in
                    for (index, value) in points.enumerated() {
                        let x = CGFloat(index) / CGFloat(max(1, points.count - 1)) * geo.size.width
                        let y = geo.size.height - 6 - CGFloat((value - minValue) / span) * (geo.size.height - 12)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct RouteCardArtBackdrop: View {
    let accent: Color
    let isSelected: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.94),
                    Color.glassMist,
                    accent.opacity(isSelected ? 0.30 : 0.16),
                    Color.pulseBlue.opacity(isSelected ? 0.16 : 0.08),
                    Color.canopyGreen.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            LinearGradient(
                colors: [Color.white.opacity(0.38), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
        }
    }
}

private struct RouteComfortDial: View {
    let percent: Int
    let accent: Color
    let isSelected: Bool

    @State private var progress: CGFloat = 0

    private var normalized: CGFloat {
        max(0, min(1, CGFloat(percent) / 100))
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.86))
                    .shadow(color: accent.opacity(0.14), radius: 8, x: 0, y: 4)

                Circle()
                    .stroke(accent.opacity(0.16), lineWidth: 5)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-92))

                BrightMapsLogoMark(size: 22, glow: false)
            }
            .frame(width: 44, height: 44)

            Text("Comfort \(percent)")
                .font(.system(size: 9, weight: .black, design: .rounded))
                .textCase(.uppercase)
                .tracking(0.2)
                .foregroundStyle(Color.canopyGreen)
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                .monospacedDigit()
                .contentTransition(.numericText())
                .frame(width: 58)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(accent.opacity(0.18), lineWidth: 1)
                )
        }
        .frame(width: 60)
        .scaleEffect(isSelected ? 1.04 : 1.0)
        .onAppear {
            withAnimation(.spring(response: 0.72, dampingFraction: 0.78).delay(0.1)) {
                progress = normalized
            }
        }
        .onChange(of: percent) { _, _ in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                progress = normalized
            }
        }
    }
}

private struct CompactShadeTimelineStrip: View {
    let points: [ShadeTimepoint]
    @State private var appeared = false
    @State private var selectedIndex: Int?

    private var displayPoints: [ShadeTimepoint] {
        Array(points.prefix(24))
    }

    private var weights: [CGFloat] {
        guard !displayPoints.isEmpty else { return [] }
        guard displayPoints.count > 1 else { return [1] }
        let minutes = displayPoints.map(\.minute)
        var raw: [CGFloat] = []
        for index in displayPoints.indices {
            let delta: Int
            if index < displayPoints.count - 1 {
                delta = max(1, minutes[index + 1] - minutes[index])
            } else {
                delta = max(1, minutes[index] - minutes[max(0, index - 1)])
            }
            raw.append(CGFloat(delta))
        }
        let total = max(1, raw.reduce(0, +))
        return raw.map { $0 / total }
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(displayPoints.enumerated()), id: \.offset) { index, point in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(timelineColor(for: point).opacity(point.shadeType?.lowercased() == "exposed" ? 0.5 : 0.95))
                        .frame(width: max(4, geo.size.width * weights[index]))
                        .scaleEffect(x: appeared ? 1 : 0.2, y: 1, anchor: .leading)
                        .opacity(appeared ? 1 : 0)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .stroke(Color.white.opacity(selectedIndex == index ? 0.7 : 0), lineWidth: 1)
                        )
                        .onTapGesture {
                            selectedIndex = index
                        }
                        .accessibilityLabel(point.shadeLabel ?? "\(Int((point.shade * 100).rounded()))% shaded")
                        .animation(.easeOut(duration: 0.4).delay(Double(index) * 0.018), value: appeared)
                }
            }
        }
        .onAppear { appeared = true }
    }
}

private func timelineColor(for point: ShadeTimepoint) -> Color {
    if let hex = point.shadeColorHex, !hex.isEmpty {
        return Color(hex: hex)
    }
    switch point.shadeType?.lowercased() {
    case "tree", "canopy":
        return Color(hex: "#2D6A4F")
    case "building":
        return Color(hex: "#D4A843")
    case "combined", "mixed":
        return Color(hex: "#1A6E3A")
    case "exposed", "sun", "none":
        return Color(hex: "#F5F0D0")
    default:
        let normalized = max(0.05, min(1, CGFloat(point.shade > 1 ? point.shade / 100 : point.shade)))
        return normalized > 0.7 ? .forestGreen : normalized > 0.45 ? .safeGreen : normalized > 0.25 ? .brightAmber : Color(hex: "#F5F0D0")
    }
}

private struct RouteExperienceWave: View {
    let timeline: [ShadeTimepoint]
    let accent: Color
    @State private var appeared = false

    private var displayPoints: [ShadeTimepoint] {
        Array(timeline.prefix(18))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Shade rhythm", systemImage: "waveform.path.ecg")
                    .font(.brightNano.weight(.black))
                    .foregroundStyle(Color.labelSecondary)
                Spacer()
                Text("now → arrival")
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.labelTertiary)
            }

            HStack(alignment: .bottom, spacing: 4) {
                if displayPoints.isEmpty {
                    ForEach(0..<8, id: \.self) { index in
                        waveBar(score: index.isMultiple(of: 2) ? 0.68 : 0.42, index: index)
                    }
                } else {
                    ForEach(Array(displayPoints.enumerated()), id: \.element.id) { index, point in
                        waveBar(point: point, index: index)
                    }
                }
            }
            .frame(height: 44)
        }
        .padding(11)
        .background(Color.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(accent.opacity(0.14), lineWidth: 1)
        )
        .onAppear {
            withAnimation(.easeOut(duration: 0.55)) {
                appeared = true
            }
        }
    }

    private func waveBar(point: ShadeTimepoint, index: Int) -> some View {
        let score = point.shade
        let normalized = max(0.05, min(1, CGFloat(score > 1 ? score / 100 : score)))
        let color = timelineColor(for: point)
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.45), color],
                    startPoint: .bottom,
                    endPoint: .top
                )
            )
            .frame(maxWidth: .infinity)
            .frame(height: appeared ? 10 + normalized * 34 : 5)
            .animation(.spring(response: 0.48, dampingFraction: 0.78).delay(Double(index) * 0.025), value: appeared)
    }

    private func waveBar(score: Float, index: Int) -> some View {
        waveBar(point: ShadeTimepoint(minute: index, shade: score), index: index)
    }
}

private struct RouteMetricCapsule: View {
    let title: String
    let value: String
    let detail: String
    let tint: Color
    let score: Float

    @State private var progress: CGFloat = 0

    private var normalized: CGFloat {
        max(0, min(1, CGFloat(score > 1 ? score / 100 : score)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased())
                    .font(.brightNano.weight(.black))
                    .foregroundStyle(Color.labelTertiary)
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.labelTertiary.opacity(0.12))
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 6)

            Text(detail)
                .font(.brightNano.weight(.semibold))
                .foregroundStyle(Color.labelSecondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(Color.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(tint.opacity(0.14), lineWidth: 1))
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.82).delay(0.12)) {
                progress = normalized
            }
        }
    }
}

private struct RouteInsightBadge: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.labelTertiary)
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                Text(value)
                    .font(.brightMicro.weight(.black))
                    .foregroundStyle(Color.labelPrimary)
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct FlowingRouteNotes: View {
    let highlights: [String]
    let warnings: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(highlights.enumerated()), id: \.offset) { _, note in
                noteRow(icon: "checkmark.circle.fill", text: note, tint: .safeGreen)
            }
            ForEach(Array(warnings.enumerated()), id: \.offset) { _, note in
                noteRow(icon: "exclamationmark.triangle.fill", text: note, tint: .brightAmber)
            }
        }
    }

    private func noteRow(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            Text(text)
                .font(.brightNano.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.76))
                .brightTwoLineFit()
            Spacer(minLength: 0)
        }
    }
}

private struct RouteCardStats: View {
    let route: ComfortRoute
    let accent: Color
    @State private var progress: CGFloat = 0

    private var directSunMinutes: Int {
        return Int((Double(route.analytics.duration_minutes) * max(0, 1 - Double(route.analytics.avg_shade_score))).rounded())
    }

    private var cleanQuietScore: Float {
        (route.analytics.avg_noise_score + route.analytics.avg_aqi_score) / 2
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.labelTertiary.opacity(0.12))
                    Capsule()
                        .fill(LinearGradient(colors: [Color.dangerRed, Color.brightAmber, Color.forestGreen], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 9)
            .overlay(alignment: .trailing) {
                Text("\(directSunMinutes)m direct sun")
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.labelSecondary)
                    .padding(.trailing, 2)
                    .offset(y: -17)
            }

            HStack(spacing: 8) {
                statTile(
                    title: "Shade",
                    value: "\(Int((route.analytics.avg_shade_score * 100).rounded()))%",
                    foot: route.analytics.shade_data_tier,
                    tint: .forestGreen
                )
                statTile(title: "Calm", value: "\(Int((cleanQuietScore * 100).rounded()))", foot: "air + quiet", tint: .skyBlue)
                statTile(title: "Green", value: "\(Int((route.analytics.avg_green_score * 100).rounded()))", foot: "streetscape", tint: .forestGreen)
            }
        }
        .padding(12)
        .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.82).delay(0.12)) {
                progress = CGFloat(route.analytics.avg_shade_score)
            }
        }
    }

    private func statTile(title: String, value: String, foot: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.brightNano.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Color.labelTertiary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(foot)
                .font(.brightNano)
                .foregroundStyle(Color.labelSecondary)
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RouteIdentityBadge: View {
    let grade: String
    let accent: Color

    var body: some View {
        VStack(spacing: 1) {
            Text(grade)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
            Text("fit")
                .font(.brightNano.weight(.semibold))
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(width: 52, height: 52)
        .background(accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(0.28), lineWidth: 1)
        )
    }
}

// MARK: - ShadeScoreRing
/// Animated circular arc showing the shade score with an amber→green gradient.
struct ShadeScoreRing: View {
    let score: Float      // 0.0–1.0
    var size: CGFloat = 56

    @State private var progress: Float = 0

    var body: some View {
        ZStack {
            // Track
            Circle()
                .stroke(Color.labelTertiary.opacity(0.15), lineWidth: 5)

            // Filled arc
            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(
                    AngularGradient(
                        colors: BrightMapsTheme.Gradient.shadeArc,
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            // Center label
            VStack(spacing: 0) {
                Text("\(Int((score * 100).rounded()))%")
                    .font(.brightMicro.weight(.bold))
                    .foregroundStyle(Color.scoreColor(for: score))
                Text("shade")
                    .font(.brightNano)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.reveal) {
                progress = score
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shade score \(Int((score * 100).rounded())) percent")
    }
}

// MARK: - ScoreCell
/// Premium metric cell: icon + label above, progress bar + percentage below.
struct ScoreCell: View {
    let icon: String
    let label: String
    let score: Float     // 0.0–1.0
    let iconColor: Color

    @State private var appeared = false
    @State private var animatedProgress: Float = 0

    private var scoreColor: Color { Color.scoreColor(for: score) }
    private var pct: Int { Int((score * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Icon + label row
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.brightSmall.weight(.semibold))
                    .foregroundStyle(appeared ? iconColor : iconColor.opacity(0.3))
                    .frame(width: 18)
                    .animation(BrightMapsTheme.Anim.spring.delay(0.05), value: appeared)

                Text(label)
                    .font(.brightNano)
                    .foregroundStyle(Color.labelSecondary)

                Spacer(minLength: 0)
            }

            // Progress bar with percentage
            VStack(spacing: 4) {
                // Animated progress bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        // Track
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.labelTertiary.opacity(0.12))

                        // Progress fill
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [scoreColor.opacity(0.7), scoreColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: geo.size.width * CGFloat(animatedProgress))
                    }
                }
                .frame(height: 4)

                // Percentage value
                Text("\(pct)%")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(scoreColor)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(scoreColor.opacity(0.15), lineWidth: 0.5)
        )
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.reveal.delay(0.1)) {
                animatedProgress = score
                appeared = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(pct) percent")
    }
}

// MARK: - ContextualBadge

private struct ContextualBadge: View {
    var icon: String
    var text: String
    var tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
                .brightSingleLineFit()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Preview
#Preview {
    ScrollView {
        VStack(spacing: 14) {
            RouteComparisonCard(route: ComfortRoute.sample, isSelected: true, onTap: {})
            RouteComparisonCard(route: ComfortRoute.sampleRoutes[1], isSelected: false, onTap: {})
        }
        .padding()
    }
    .background(Color.sheetBackground)
    .environmentObject(AppState())
    .environmentObject(TripLogStore())
}
