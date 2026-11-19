import SwiftUI

// MARK: - ShadeCoverageBar
private struct ShadeCoverageBar: View {
    var score: Double   // 0–100
    var source: ShadeSource = .none
    var confidence: Double = 1.0
    var isFetching: Bool = false
    var isDaylight: Bool = true

    @State private var animatedFraction: CGFloat = 0

    private var barColor: Color {
        if !isDaylight { return .labelTertiary }
        if score >= 60 { return .skyBlue }
        if score >= 35 { return .brightAmber }
        return .dangerRed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 0) {
                Image(systemName: isDaylight ? "sun.max.fill" : "moon.stars.fill")
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(isDaylight ? Color.brightAmber : Color.labelTertiary)
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(UIColor.separator))
                            .frame(height: 6)
                        Capsule()
                            .fill(LinearGradient(
                                colors: [barColor.opacity(0.8), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                            .frame(width: geo.size.width * animatedFraction, height: 6)
                            .animation(.spring(response: 0.7, dampingFraction: 0.8), value: animatedFraction)
                    }
                }
                .frame(height: 6)
                Image(systemName: "tree.fill")
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(isDaylight ? Color.forestGreen : Color.labelTertiary)
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
            }
            HStack {
                HStack(spacing: 4) {
                    Text(isDaylight ? "Shade coverage" : "Shade coverage (night)")
                    if isDaylight, source.normalized != .none {
                        Text("- \(source.displayLabel)")
                    }
                    if confidence < 0.55 {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.brightNano.weight(.bold))
                            .foregroundStyle(Color.brightAmber)
                    }
                }
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
                Spacer()
                Text(isFetching ? "Loading" : "\(Int(score.rounded()))%")
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(barColor)
            }
        }
        .onAppear { animatedFraction = CGFloat(score) / 100.0 }
        .onChange(of: score) { _, newValue in
            animatedFraction = CGFloat(newValue) / 100.0
        }
    }
}

// MARK: - StressLevelBar
/// A PQS ("path quality score" / traffic-stress) twin of ShadeCoverageBar
/// above — same icon-bar-icon + label-row shape, applied to
/// `route.pathQuality` instead of shade. `score` is 0-100 with higher =
/// calmer (mirrors the semantics already used by the PQS badge elsewhere in
/// this file), so a fuller, greener bar reads as "calmer streets," matching
/// ShadeCoverageBar's positive-framing convention (fuller = better).
private struct StressLevelBar: View {
    var pathQuality: RoutePathQuality

    @State private var animatedFraction: CGFloat = 0

    /// Mirrors pathQualityColor(_:) below — purely string-based tint from
    /// the server's own label text, never derived from the raw score
    /// (CLAUDE.md §3.1).
    private var barColor: Color {
        let lower = pathQuality.label.lowercased()
        if lower.contains("quiet") || lower.contains("calm") { return .safeGreen }
        if lower.contains("busy") || lower.contains("high") || lower.contains("stress") { return .dangerRed }
        return .brightAmber
    }

    /// Bar fill length — like barColor above, derived purely from the
    /// server's label text, never the raw score (CLAUDE.md §3.1). Bands
    /// mirror the PQS label tiers (spec §4.4: Quiet route / Mostly calm
    /// streets / Some busy stretches / Busy roads); each fraction is a
    /// representative midpoint of its tier, not a decoded number.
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
                // Neutral decorative bookend marking the "calm" pole of the
                // bar — car.fill (below) remains the only icon carrying live
                // PQS meaning in this file, so this stays a plain dot rather
                // than a second traffic-stress symbol.
                Image(systemName: "circle.fill")
                    .font(.system(size: 6, weight: .semibold))
                    .foregroundStyle(Color.labelTertiary)
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(UIColor.separator))
                            .frame(height: 6)
                        Capsule()
                            .fill(LinearGradient(
                                colors: [barColor.opacity(0.8), barColor],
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
                    .foregroundStyle(barColor)
                    .frame(width: IconSize.xs)
                    .accessibilityHidden(true)
            }
            HStack {
                Text(pathQuality.label)
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
                Spacer()
            }
        }
        .onAppear { animatedFraction = labelFraction }
        .onChange(of: pathQuality.label) { _, _ in
            animatedFraction = labelFraction
        }
    }
}

// MARK: - StreetPill
private struct StreetPill: View {
    var name: String
    var body: some View {
        Text(name)
            .font(.brightMicro)
            .foregroundStyle(Color.labelSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.labelPrimary.opacity(0.07))
            .clipShape(Capsule())
    }
}

// MARK: - TransitLinePill
private struct TransitLinePill: View {
    var line: TransitLine
    var body: some View {
        HStack(spacing: 4) {
            Text(line.emoji)
                .font(.brightTiny)
            Text(line.name)
                .font(.brightMicro)
                .fontWeight(.semibold)
                .foregroundStyle(line.color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(line.color.opacity(0.12))
        .clipShape(Capsule())
    }
}

// MARK: - RouteOptionCard
struct RouteOptionCard: View {
    var route: Route
    var index: Int = 0
    var travelMode: TravelMode
    var departureDate: Date? = nil
    /// True while this route's shade data is still being computed well past
    /// the normal few-second window — almost always a first-time cold load
    /// of a large city's pedestrian graph (can take several minutes). Shown
    /// as an honest "still preparing" message instead of leaving the shade
    /// section looking silently broken.
    var isLongRunningEnrichment: Bool = false
    @Binding var isSelected: Bool
    var onSelect: () -> Void

    @State private var isPressed = false
    @State private var previewShadePercent: Double?
    @State private var previewShadeFetching = false
    @State private var previewShadeSource: ShadeSource = .none
    @State private var previewShadeConfidence: Double = 1.0
    private let shadeAPIClient = ShadeAPIClient()

    private var accentColor: Color { route.type.modeAccentColor(for: travelMode) }
    /// The narrative text below the bar is generated server-side from
    /// shadeSummary's own percentage — if the bar showed a different number
    /// (route.shadeScore's raw avg_shade_percent, or a separately re-sampled
    /// live-preview average), the two could legitimately disagree by a point
    /// or two even with identical rounding, since they're not always the same
    /// underlying computation. Preferring shadeSummary here keeps the number
    /// and the sentence describing it in sync.
    private var displayShadeScore: Double {
        if route.shadeSummary?.hasData == true, let summaryPct = route.shadeSummary?.shadePercentage {
            return Double(summaryPct)
        }
        return previewShadePercent ?? route.shadeScore
    }
    private var showsShadeCoverage: Bool {
        FeatureGate.isEnabled(.shadeRouting) && travelMode == .walking && route.shouldShowShadeFeatures
    }
    private var showsLongRunningEnrichmentNotice: Bool {
        FeatureGate.isEnabled(.shadeRouting) && travelMode == .walking && isLongRunningEnrichment
    }

    /// Human-readable sentence explaining the route's shade (e.g. "Tree canopy
    /// covers most of this route"). Filtered to skip empty/negative placeholders.
    private var shadeNarrativeText: String? {
        let raw = route.shadeSummary?.shadeNarrative
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty,
              !text.localizedCaseInsensitiveContains("not available"),
              !text.localizedCaseInsensitiveContains("unavailable") else {
            return nil
        }
        return text
    }

    private var cardAccessibilityLabel: String {
        let canShowShade = FeatureGate.isEnabled(.shadeRouting)
        let via = route.prominentViaNames.first ?? route.displayName(for: travelMode, allowShadeFeatures: canShowShade)
        // Match the visible ShadeCoverageBar number exactly (same source, same
        // rounding) so VoiceOver never reads a different percentage than what's
        // on screen.
        let shade = canShowShade && route.shouldShowShadeFeatures ? "\(Int(displayShadeScore.rounded()))% shaded. " : ""
        return "Route \(index + 1): \(route.durationMinutes.formattedDuration). \(shade)\(String(format: "%.1f miles", route.distanceMiles)) via \(via)"
    }

    var body: some View {
        // Use VStack + gesture instead of Button so the parent ScrollView retains
        // full priority for vertical pan gestures (Button eats swipe touches on iOS).
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)

            if !route.prominentViaNames.isEmpty {
                viaRow
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            Divider()
                .opacity(0.5)
                .padding(.horizontal, 14)

            modeContent
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 14)
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(accentSidebar)
        .overlay(selectionBorder)
        .shadow(
            color: isSelected ? accentColor.opacity(0.22) : ShadowToken.card.color,
            radius: isSelected ? 14 : ShadowToken.card.radius,
            x: 0,
            y: isSelected ? 6 : ShadowToken.card.y
        )
        .scaleEffect(isPressed ? 0.97 : (isSelected ? 1.01 : 1.0))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isSelected)
        .animation(.spring(response: 0.2, dampingFraction: 0.75), value: isPressed)
        .contentShape(Rectangle())
        // High-priority tap for selection; low-drag-distance so ScrollView still scrolls
        .onTapGesture {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { onSelect() }
        }
        // Provides the press-down visual only — simultaneousGesture lets the ScrollView scroll
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let isPressDown = abs(v.translation.height) < 6 && abs(v.translation.width) < 6
                    if isPressDown && !isPressed { withAnimation { isPressed = true } }
                    else if !isPressDown && isPressed { withAnimation { isPressed = false } }
                }
                .onEnded { _ in withAnimation { isPressed = false } }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(cardAccessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .task(id: route.id) {
            await fetchPreviewShadeIfNeeded()
        }
    }

    // MARK: - Header
    private var headerRow: some View {
        HStack(alignment: .top, spacing: 8) {
            // Left: type label + big duration
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: route.type.modeSFSymbol(for: travelMode))
                        .font(.brightMicro.weight(.semibold))
                        .foregroundStyle(accentColor)
                    Text(route.displayName(for: travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting)))
                        .font(.brightCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(accentColor)
                    if route.isRecommended {
                        Text("Best")
                            .font(.brightNano.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.forestGreen)
                            .clipShape(Capsule())
                    }
                }
                DurationMetricText(
                    minutes: route.durationMinutes,
                    numberSize: 30,
                    unitScale: 0.58,
                    color: Color.labelPrimary
                )
            }

            Spacer(minLength: 8)

            // Right: distance
            VStack(alignment: .trailing, spacing: 3) {
                Text(String(format: "%.1f mi", route.distanceMiles))
                    .font(.brightCaption)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(.top, 3)
        }
    }

    private var viaRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("VIA")
                .font(.brightNano.weight(.black))
                .foregroundStyle(accentColor)
            Text(route.prominentViaNames.joined(separator: " & "))
                .font(.brightMicro)
                .fontWeight(.semibold)
                .foregroundStyle(Color.labelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Mode content router
    @ViewBuilder
    private var modeContent: some View {
        switch travelMode {
        case .walking:   walkingContent
        case .bicycling: cyclingContent
        case .transit:   transitContent
        }
    }

    // MARK: - Walking
    private var walkingContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsShadeCoverage {
                ShadeCoverageBar(
                    score: displayShadeScore,
                    source: previewShadeSource,
                    confidence: previewShadeConfidence,
                    isFetching: previewShadeFetching,
                    isDaylight: route.shadeSummary?.isDaylight ?? true
                )

                if let character = route.shadeCharacterLabel {
                    Text(character.text)
                        .font(.captionMedium)
                        .foregroundStyle(character.color)
                }

                // Plain-language explanation of the route's shade — generated
                // server-side from this route's actual composition (tree-only
                // nationwide estimate, tree+building mix in a verified city,
                // or a nighttime explanation), not a static disclaimer.
                if let narrative = shadeNarrativeText {
                    Text(narrative)
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if showsLongRunningEnrichmentNotice {
                // showsShadeCoverage requires route.shouldShowShadeFeatures,
                // which is correctly false during a cold load (no real data
                // yet) — but that's exactly when this message needs to show,
                // so it's independent of that gate.
                Label {
                    Text("Still preparing shade data for this area — this can take a few minutes the first time.")
                } icon: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            // Traffic-stress twin of the shade bar above — free tier, no
            // FeatureGate check (matches the PQS badge below). Omitted
            // entirely when unscored (CLAUDE.md §3.1).
            if let pathQuality = route.pathQuality, pathQuality.score != nil {
                StressLevelBar(pathQuality: pathQuality)
            }

            // Safety + noise badges row
            HStack(spacing: 8) {
                if route.safetyDataAvailable {
                    HStack(spacing: 4) {
                        Image(systemName: "shield.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(safetyLabel)
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(safetyColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(safetyColor.opacity(0.12))
                    .clipShape(Capsule())
                }

                // Noise badge
                HStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.brightTiny.weight(.semibold))
                    Text(noiseLabel)
                        .font(.brightMicro)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(noiseColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(noiseColor.opacity(0.12))
                .clipShape(Capsule())

                // Traffic stress (PQS) badge — free tier, no FeatureGate check.
                // Omitted entirely when score is nil (unverified street data).
                if let pathQuality = route.pathQuality, pathQuality.score != nil {
                    HStack(spacing: 4) {
                        Image(systemName: "car.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(pathQuality.label)
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(pathQualityColor(pathQuality.label))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(pathQualityColor(pathQuality.label).opacity(0.12))
                    .clipShape(Capsule())
                }

                Spacer(minLength: 0)
            }

            // Pro-gated crossing detail — the fuller sentence (e.g. "Crosses
            // Peachtree St at an unmarked crossing.") below the free-tier
            // traffic-stress badge above.
            if FeatureGate.isEnabled(.pathQualityCrossingDetail), let detail = route.pathQuality?.detail, route.pathQuality?.score != nil {
                Text(detail)
                    .font(.brightNano)
                    .foregroundStyle(Color.labelSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

        }
    }

    // MARK: - Cycling
    private var cyclingContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Elevation + safety row
            HStack(spacing: 12) {
                // Omit the elevation pill entirely when no climb data — never show "0 ft".
                if route.elevationGainFt > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.forward")
                            .font(.brightSmall.weight(.bold))
                            .foregroundStyle(Color.brightAmber)
                        Text("\(route.elevationGainFt) ft")
                            .font(.brightCaption)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        Text("gain")
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.brightAmber.opacity(0.10))
                    .clipShape(Capsule())
                }

                if route.safetyDataAvailable {
                    HStack(spacing: 5) {
                        Image(systemName: "shield.fill")
                            .font(.brightTiny.weight(.semibold))
                            .foregroundStyle(safetyColor)
                        Text(safetyLabel)
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                            .foregroundStyle(safetyColor)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(safetyColor.opacity(0.10))
                    .clipShape(Capsule())
                }

                if let pathQuality = route.pathQuality, pathQuality.score != nil {
                    HStack(spacing: 5) {
                        Image(systemName: "car.fill")
                            .font(.brightTiny.weight(.semibold))
                            .foregroundStyle(pathQualityColor(pathQuality.label))
                        Text(pathQuality.label)
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                            .foregroundStyle(pathQualityColor(pathQuality.label))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(pathQualityColor(pathQuality.label).opacity(0.10))
                    .clipShape(Capsule())
                }

                Spacer(minLength: 0)
            }

            // Pro-gated crossing detail — the fuller sentence (e.g. "Crosses
            // Peachtree St at an unmarked crossing.") below the free-tier
            // traffic-stress badge above.
            if FeatureGate.isEnabled(.pathQualityCrossingDetail), let detail = route.pathQuality?.detail, route.pathQuality?.score != nil {
                Text(detail)
                    .font(.brightNano)
                    .foregroundStyle(Color.labelSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Traffic-stress bar — grouped with the bike infrastructure bar
            // below since cycling has no ShadeCoverageBar to sit next to.
            // Omitted entirely when unscored (CLAUDE.md §3.1).
            if let pathQuality = route.pathQuality, pathQuality.score != nil {
                StressLevelBar(pathQuality: pathQuality)
            }

            // Bike infrastructure bar
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(bikeLaneLabel)
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                    Spacer()
                    Text("\(Int(protectedBikePercent.rounded()))% protected")
                        .font(.brightMicro)
                        .fontWeight(.semibold)
                        .foregroundStyle(bikeInfraColor)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(UIColor.separator))
                            .frame(height: 6)
                        Capsule()
                            .fill(LinearGradient(
                                colors: [.safeGreen, .skyBlue],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                            .frame(width: geo.size.width * CGFloat(protectedBikePercent / 100.0), height: 6)
                    }
                }
                .frame(height: 6)
            }
        }
    }

    // MARK: - Transit
    private var transitContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !route.transitLines.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(route.transitLines) { TransitLinePill(line: $0) }
                    }
                }
            }

            HStack(spacing: 6) {
                let transfers = max(0, route.transitLines.count - 1)
                HStack(spacing: 4) {
                    Image(systemName: transfers == 0 ? "checkmark.circle.fill" : "arrow.triangle.branch")
                        .font(.brightMicro)
                        .foregroundStyle(transfers == 0 ? Color.safeGreen : Color.brightAmber)
                    Text(transfers == 0 ? "No transfers" : "\(transfers) transfer\(transfers > 1 ? "s" : "")")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.labelPrimary.opacity(0.06))
                .clipShape(Capsule())

                HStack(spacing: 4) {
                    Image(systemName: "figure.walk")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelTertiary)
                    Text("3 min walk")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.labelPrimary.opacity(0.06))
                .clipShape(Capsule())

                Spacer()

                Text("~$2.50 fare")
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelSecondary)
            }
        }
    }

    // MARK: - Card chrome
    private var cardBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.cardBackground)
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.cardBackground.opacity(0.65))
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(accentColor.opacity(0.05))
            }
        }
    }

    private var accentSidebar: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(accentColor)
                .frame(width: 4)
                .opacity(isSelected ? 1.0 : 0.35)
                .padding(.vertical, 10)
            Spacer()
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private var selectionBorder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(
                isSelected ? accentColor.opacity(0.5) : Color.clear,
                lineWidth: 1.5
            )
    }

    // MARK: - Score helpers
    private var safetyColor: Color {
        if route.safetyScore >= 70 { return .safeGreen }
        if route.safetyScore >= 50 { return .brightAmber }
        return .dangerRed
    }

    private var safetyLabel: String {
        if route.safetyScore >= 70 { return "Safe" }
        if route.safetyScore >= 50 { return "Moderate" }
        return "Watch out"
    }

    private var noiseColor: Color {
        if route.noiseScore < 35 { return .safeGreen }
        if route.noiseScore < 65 { return .brightAmber }
        return .dangerRed
    }

    private var noiseLabel: String {
        if route.noiseScore < 35 { return "Quiet" }
        if route.noiseScore < 65 { return "Moderate" }
        return "Busy"
    }

    /// Purely string-based tint from the server's own label text — never
    /// derived from a raw score (CLAUDE.md §3.1).
    private func pathQualityColor(_ label: String) -> Color {
        let lower = label.lowercased()
        if lower.contains("quiet") || lower.contains("calm") { return .safeGreen }
        if lower.contains("busy") || lower.contains("high") || lower.contains("stress") { return .dangerRed }
        return .brightAmber
    }

    private var etaString: String {
        let eta = (departureDate ?? Date()).addingTimeInterval(TimeInterval(route.durationMinutes * 60))
        let fmt = DateFormatter()
        fmt.dateFormat = "h:mm a"
        return fmt.string(from: eta)
    }

    private var bikeLaneLabel: String {
        if route.carFreeBikeCoveragePercent >= 60 { return "Car-free trail" }
        if protectedBikePercent >= 70 { return "Dedicated track" }
        if protectedBikePercent >= 45 { return "Protected lane" }
        if route.bikeInfraCoveragePercent >= 50 { return "Shared lane" }
        return "Mixed roads"
    }

    private var protectedBikePercent: Double {
        min(100, max(0, max(route.protectedBikeCoveragePercent, route.carFreeBikeCoveragePercent)))
    }

    private var bikeInfraColor: Color {
        if protectedBikePercent >= 70 { return .safeGreen }
        if protectedBikePercent >= 40 { return .skyBlue }
        if route.bikeInfraCoveragePercent >= 35 { return .brightAmber }
        return Color.labelTertiary
    }

    private func fetchPreviewShadeIfNeeded() async {
        guard travelMode == .walking else { return }
        guard FeatureGate.isEnabled(.shadeRouting) else { return }
        guard route.shouldShowShadeFeatures else {
            await MainActor.run {
                previewShadeFetching = false
                previewShadePercent = nil
                previewShadeSource = .none
                previewShadeConfidence = 0
            }
            return
        }
        let coordinates = ShadeAPIClient.sampledCoordinates(route.polylineCoords, maxPoints: 80)
        guard coordinates.count >= 2 else { return }

        await MainActor.run {
            previewShadeFetching = true
            previewShadePercent = nil
            previewShadeSource = .none
            previewShadeConfidence = 1.0
        }

        do {
            let response = try await shadeAPIClient.fetchRouteShade(coordinates: coordinates)
            let segments = response.segments
            let average = segments.isEmpty
                ? route.shadeScore
                : segments.map(\.shadePercent).reduce(0, +) / Double(segments.count)
            let sources = segments.map { $0.shadeSource.normalized }
            let sourceCounts = Dictionary(grouping: sources, by: { $0 }).mapValues(\.count)
            let confidence = segments.isEmpty
                ? 1.0
                : segments.map(\.confidence).reduce(0, +) / Double(segments.count)

            await MainActor.run {
                previewShadePercent = average
                previewShadeSource = sourceCounts.max(by: { $0.value < $1.value })?.key ?? .none
                previewShadeConfidence = confidence
                previewShadeFetching = false
            }
        } catch {
            await MainActor.run {
                previewShadeFetching = false
            }
        }
    }
}

#Preview {
    @Previewable @State var selected = Route.sampleRoutes[0].id
    @Previewable @State var mode: TravelMode = .walking

    ScrollView {
        VStack(spacing: 10) {
            Picker("Mode", selection: $mode) {
                ForEach(TravelMode.allCases) { m in Text(m.displayName).tag(m) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ForEach(Route.sampleRoutes) { route in
                RouteOptionCard(
                    route: route,
                    travelMode: mode,
                    isSelected: .constant(route.id == selected),
                    onSelect: { selected = route.id }
                )
                .padding(.horizontal)
            }
        }
        .padding(.vertical)
    }
    .background(Color.sheetBackground)
}
