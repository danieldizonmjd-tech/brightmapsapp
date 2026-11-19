import Foundation

enum BrightMapsLiveActivityStateFactory {
    @MainActor
    static func attributes(route: Route?, navState: LiveNavState, travelMode: TravelMode) -> BrightMapsActivityAttributes {
        BrightMapsActivityAttributes(
            routeId: route?.backendRouteID ?? route?.id.uuidString ?? "local-route",
            destination: navState.destinationName.isEmpty ? "Destination" : navState.destinationName,
            totalDistanceLabel: distanceLabel(miles: route?.distanceMiles ?? navState.remainingDistanceMiles),
            routeComfortScore: route?.routeComfortScore ?? navState.comfortScore,
            routeComfortLabel: route?.routeComfortLabel ?? comfortLabel(for: navState.comfortScore),
            encodedShadeStrip: encodedShadeStrip(from: navState),
            travelMode: travelMode.rawValue
        )
    }

    @MainActor
    static func contentState(
        from navState: LiveNavState,
        route: Route? = nil,
        isPro: Bool? = nil,
        rerouteAlert: ComfortReroutingAlert? = nil
    ) -> BrightMapsActivityAttributes.ContentState {
        let resolvedIsPro = isPro ?? FeatureGate.isEnabled(.liveComfortHUD)
        let eta = timeLabel(navState.estimatedArrivalTime)
        let shadeAvailable = navState.hasUsableShadeData
        let shadeBuckets = shadeAvailable ? shadeBuckets(from: navState) : []
        let shadeAhead = shadeAvailable ? (shadeBuckets.first ?? normalizedShade(navState.shadePercentRemaining)) : 0
        let aqiValue = max(0, navState.aqiValue)
        let aqiLabel = navState.aqiCategory.label.capitalized
        let pollenLabel = navState.pollenLevel.label.capitalized
        let feelsLike = navState.feelsLikeFahrenheit > 0 ? Int(navState.feelsLikeFahrenheit.rounded()) : Int(navState.temperatureFahrenheit.rounded())
        let heatSeverity = heatSeverity(for: Double(feelsLike))
        let liveScore = navState.comfortScore > 0 ? navState.comfortScore : max(40, min(96, 100 - Int((100 - navState.shadePercentRemaining) * 0.25)))
        let topBadge = route?.topClassificationBadge
        // navState.shadePrimarySource is live and position-aware — it's
        // recomputed from the segments ahead of the user's actual current
        // point on the route. route.currentShadeType reads
        // shadeSegments.first, which is always the very first segment of
        // the whole route regardless of how far the user has walked, so it
        // never changes for the length of the trip. It must only be a
        // fallback for the brief window before the first progress tick
        // populates navState, not the primary source.
        let liveShadeType = shadeType(from: navState.shadePrimarySource)
        let shadeType = shadeAvailable ? (liveShadeType ?? route?.currentShadeType) : nil

        return BrightMapsActivityAttributes.ContentState(
            nextInstruction: navState.nextStepInstruction.isEmpty ? "Continue on route" : navState.nextStepInstruction,
            nextInstructionDistance: turnDistanceLabel(miles: navState.nextStepDistanceMiles),
            followingInstruction: navState.afterNextStepInstruction,
            etaLabel: eta,
            minutesRemaining: max(0, navState.remainingMinutes),
            progressFraction: progressFraction(navState),
            distanceRemainingLabel: distanceLabel(miles: navState.remainingDistanceMiles),
            liveComfortScore: liveScore,
            shadeAheadFraction: shadeAhead,
            shadeStripBuckets: shadeBuckets,
            shadeSegments: shadeBuckets,
            shadeAvailable: shadeAvailable,
            aqiValue: aqiValue,
            aqiLabel: aqiLabel,
            aqiSeverity: aqiSeverity(navState.aqiCategory),
            pollenLabel: pollenLabel,
            pollenSeverity: pollenSeverity(navState.pollenLevel),
            feelsLikeLabel: feelsLike > 0 ? "Feels \(feelsLike)°F" : "Feels mild",
            heatSeverity: heatSeverity,
            conditionSummary: conditionSummary(shade: shadeAhead, aqiCategory: navState.aqiCategory, heatSeverity: heatSeverity),
            aqiExplanation: aqiExplanation(navState.aqiCategory),
            pollenExplanation: pollenExplanation(navState.pollenLevel),
            heatExplanation: heatExplanation(heatSeverity),
            rerouteAlertActive: rerouteAlert != nil,
            rerouteAlertLabel: rerouteAlert?.alertLabel ?? "",
            rerouteAlertDetail: rerouteAlert?.detailLabel ?? "",
            topBadgeLabel: topBadge?.displayLabel,
            topBadgeIcon: topBadge?.badgeIcon,
            topBadgeColorHex: topBadge?.badgeColorHex,
            currentShadePct: shadeAvailable ? navState.shadePercentRemaining : nil,
            shadeType: shadeType,
            isPro: resolvedIsPro
        )
    }

    @MainActor
    static func encodedShadeStrip(from navState: LiveNavState) -> String {
        guard navState.hasUsableShadeData else { return "[]" }
        let values = shadeBuckets(from: navState)
        guard let data = try? JSONEncoder().encode(values),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    static func distanceLabel(miles: Double) -> String {
        if miles <= 0 { return "Almost there" }
        if miles < 0.15 { return "A short stretch left" }
        return String(format: "%.1f miles", miles)
    }

    private static func turnDistanceLabel(miles: Double) -> String {
        if miles <= 0.01 { return "now" }
        if miles < 0.1 { return "\(max(25, Int((miles * 5280).rounded()))) ft" }
        return String(format: "%.1f mi", miles)
    }

    private static func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    @MainActor
    private static func shadeBuckets(from navState: LiveNavState) -> [Double] {
        let raw = navState.shadeSegments.isEmpty ? Array(repeating: navState.shadePercentRemaining, count: 10) : navState.shadeSegments
        var values = raw.map { normalizedShade($0) }
        if values.count < 10 {
            values.append(contentsOf: Array(repeating: values.last ?? normalizedShade(navState.shadePercentRemaining), count: 10 - values.count))
        }
        return Array(values.prefix(10))
    }

    private static func normalizedShade(_ value: Double) -> Double {
        let percent = value > 1 ? value / 100 : value
        return min(1, max(0, percent))
    }

    private static func progressFraction(_ navState: LiveNavState) -> Double {
        let completed = max(0, navState.completedDistanceMiles)
        let total = completed + max(0, navState.remainingDistanceMiles)
        guard total > 0 else { return 0 }
        return min(1, max(0, completed / total))
    }

    private static func comfortLabel(for score: Int) -> String {
        switch score {
        case 85...100: return "Excellent"
        case 70...84: return "Very comfortable"
        case 55...69: return "Comfortable"
        case 40...54: return "Decent"
        case 25...39: return "Challenging"
        default: return "Difficult"
        }
    }

    private static func aqiSeverity(_ category: LiveNavState.AQICategory) -> String {
        switch category {
        case .good: return "good"
        case .moderate: return "moderate"
        default: return "poor"
        }
    }

    private static func pollenSeverity(_ level: LiveNavState.PollenLevel) -> String {
        switch level {
        case .low: return "low"
        case .moderate: return "moderate"
        default: return "high"
        }
    }

    private static func heatSeverity(for feelsLike: Double) -> String {
        if feelsLike < 80 { return "comfortable" }
        if feelsLike < 95 { return "warm" }
        return "hot"
    }

    private static func conditionSummary(shade: Double, aqiCategory: LiveNavState.AQICategory, heatSeverity: String) -> String {
        var parts: [String] = []
        if shade >= 0.7 { parts.append("Good shade") }
        else if shade < 0.3 { parts.append("Exposed") }
        if aqiSeverity(aqiCategory) == "poor" { parts.append("poor air") }
        if heatSeverity == "hot" { parts.append("very warm") }
        return parts.isEmpty ? "Comfortable conditions" : parts.joined(separator: " · ")
    }

    private static func aqiExplanation(_ category: LiveNavState.AQICategory) -> String {
        switch category {
        case .good: return "Air quality is good right now. No concerns for your walk."
        case .moderate: return "Air quality is acceptable. Sensitive people may notice minor symptoms."
        default: return "Air quality is reduced ahead. Consider a calmer route or returning later."
        }
    }

    private static func pollenExplanation(_ level: LiveNavState.PollenLevel) -> String {
        switch level {
        case .low: return "Pollen is low, so most people should feel comfortable outside."
        case .moderate: return "Pollen is noticeable today. Sensitive walkers may want a gentler route."
        default: return "Pollen is elevated. BrightMaps will favor clearer corridors when possible."
        }
    }

    private static func heatExplanation(_ severity: String) -> String {
        switch severity {
        case "comfortable": return "Heat is not a major concern on this stretch."
        case "warm": return "It feels warm outside. Shade and water breaks will help."
        default: return "Heat is high. Prefer shade and consider a shorter route."
        }
    }

    private static func shadeType(from source: ShadeSource) -> String? {
        switch source.normalized {
        case .building:
            return "building"
        case .canopy, .tree:
            return "tree"
        case .mixed:
            return "combined"
        case .none:
            return nil
        case .awning:
            return "building"
        }
    }
}
