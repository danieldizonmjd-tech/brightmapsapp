import SwiftUI

struct ComfortScorePill: View {
    let score: Int
    let label: String

    private var scoreColor: Color {
        switch score {
        case 85...100: return Color(hex: "#1A6E3A")
        case 70..<85: return Color(hex: "#5A9E87")
        case 55..<70: return Color(hex: "#D4A843")
        case 40..<55: return Color(hex: "#BA7517")
        default: return Color(hex: "#A32D2D")
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Text("\(score)")
                .font(.custom("Fraunces", size: 16).weight(.bold))
                .foregroundStyle(scoreColor)
                .monospacedDigit()

            Text("·")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary)

            Text(label)
                .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                .foregroundStyle(scoreColor)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(scoreColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel("Comfort score \(score), \(label)")
    }
}

struct RouteStatChip: View {
    let icon: String
    let value: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(value)
                .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(Color.labelSecondary)
        .accessibilityLabel(value)
    }
}

struct RoutePolylinePreview: View {
    let route: Route
    let classifications: [RouteClassification]

    private var dominantShadeColor: Color {
        if let shade = classifications.first(where: { $0.key == .shadeOptimized }) {
            return Color.shadeTypeColor(shade.shadeType)
        }
        if classifications.contains(where: { $0.key == .canopyWalk }) {
            return Color.forestGreenLight
        }
        return Color.textMuted
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.divider)
                    .frame(height: 6)
                    .frame(maxWidth: .infinity)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                if !route.shadeSegments.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(route.shadeSegments) { segment in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.shadeTypeColor(segment.shadeType, shadePercent: segment.shadePercent))
                                .frame(
                                    width: segmentWidth(segment, totalWidth: geo.size.width),
                                    height: 6
                                )
                        }
                        Spacer(minLength: 0)
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                } else if let shadePercent = route.avgShadePercent, shadePercent > 0 {
                    HStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(dominantShadeColor)
                            .frame(width: geo.size.width * CGFloat(min(100, max(0, shadePercent)) / 100), height: 6)
                        Spacer(minLength: 0)
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }

                Circle()
                    .fill(Color.surfaceCard)
                    .overlay(Circle().stroke(Color.divider, lineWidth: 1.5))
                    .frame(width: 10, height: 10)
                    .position(x: 5, y: geo.size.height / 2)

                Circle()
                    .fill(dominantShadeColor)
                    .frame(width: 10, height: 10)
                    .position(x: geo.size.width - 5, y: geo.size.height / 2)
            }
        }
        .accessibilityHidden(true)
    }

    private func segmentWidth(_ segment: RouteShadeSegment, totalWidth: CGFloat) -> CGFloat {
        if let start = segment.startPct, let end = segment.endPct, end > start {
            return max(2, totalWidth * CGFloat(end - start))
        }
        let count = max(1, route.shadeSegments.count)
        return max(2, totalWidth / CGFloat(count) - 2)
    }
}

struct BadgeGrid: View {
    let classifications: [RouteClassification]

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(classifications.sorted { $0.displayPriority < $1.displayPriority }) { badge in
                BadgeGridCell(classification: badge)
            }
        }
    }
}

struct BadgeGridCell: View {
    let classification: RouteClassification
    @State private var showDetail = false

    var body: some View {
        Button { showDetail = true } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.badgeBackground(classification.badgeColorHex))
                        .frame(width: 36, height: 36)
                    Image(systemName: classification.badgeIcon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(classification.badgeColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(classification.displayLabel)
                        .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                        .minimumScaleFactor(0.75)

                    if let sublabel = classification.displaySublabel {
                        Text(sublabel)
                            .font(.custom("Plus Jakarta Sans", size: 11))
                            .foregroundStyle(Color.labelSecondary)
                            .minimumScaleFactor(0.75)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
            .padding(12)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.badgeBorder(classification.badgeColorHex), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(classification.displayLabel). \(classification.displaySublabel ?? "Route badge")")
        .sheet(isPresented: $showDetail) {
            BadgeDetailSheet(classification: classification)
        }
    }
}

struct ShadeTimelineStrip: View {
    let route: Route
    @State private var appeared = false
    @State private var selectedSegmentID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Shade along this route")
                    .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)
                Spacer()
                if let shadeAvg = route.avgShadePercent {
                    Text("\(Int(shadeAvg.rounded()))% shaded")
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(Color.labelSecondary)
                }
            }

            if let summary = route.shadeSummary, summary.hasData {
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.shadeLabel)
                        .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    if !summary.shadeNarrative.isEmpty {
                        Text(summary.shadeNarrative)
                            .font(.custom("Plus Jakarta Sans", size: 11))
                            .foregroundStyle(Color.labelSecondary)
                    }
                    if !summary.canopyAvailable && summary.shadowAvailable {
                        Text("Building shade only")
                            .font(.custom("Plus Jakarta Sans", size: 10).weight(.semibold))
                            .foregroundStyle(Color(hex: "#D4A843"))
                    }
                }
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    if !route.shadeSegments.isEmpty {
                        ForEach(route.shadeSegments) { segment in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.shadeTypeColor(segment.shadeType, shadePercent: segment.shadePercent))
                                .frame(width: timelineWidth(segment, totalWidth: geo.size.width), height: 12)
                                .scaleEffect(x: appeared ? 1 : 0.2, y: 1, anchor: .leading)
                                .opacity(appeared ? 1 : 0)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .stroke(Color.labelPrimary.opacity(selectedSegmentID == segment.id ? 0.55 : 0), lineWidth: 1)
                                )
                                .onTapGesture { selectedSegmentID = segment.id }
                                .accessibilityLabel(segment.shadeLabel ?? "\(Int(segment.shadePercent.rounded()))% shaded")
                                .animation(.easeOut(duration: 0.4).delay(Double(segment.segmentIndex) * 0.018), value: appeared)
                        }
                    } else if let avg = route.avgShadePercent {
                        HStack(spacing: 0) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color(hex: "#2D6A4F"))
                                .frame(width: geo.size.width * CGFloat(min(100, max(0, avg)) / 100), height: 12)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color(hex: "#F5F0D0").opacity(0.5))
                                .frame(width: geo.size.width * CGFloat(1 - min(100, max(0, avg)) / 100), height: 12)
                        }
                        .scaleEffect(x: appeared ? 1 : 0.2, y: 1, anchor: .leading)
                        .animation(.easeOut(duration: 0.4), value: appeared)
                    }
                }
            }
            .frame(height: 12)

            HStack(spacing: 12) {
                ShadeTypeLegendItem(color: Color(hex: "#2D6A4F"), label: "Tree shade")
                ShadeTypeLegendItem(color: Color(hex: "#D4A843"), label: "Building shade")
                ShadeTypeLegendItem(color: Color(hex: "#1A6E3A"), label: "Both")
                ShadeTypeLegendItem(color: Color(hex: "#F5F0D0").opacity(0.5), label: "Exposed")
            }
        }
        .onAppear { appeared = true }
    }

    private func timelineWidth(_ segment: RouteShadeSegment, totalWidth: CGFloat) -> CGFloat {
        if let start = segment.startPct, let end = segment.endPct, end > start {
            return max(2, totalWidth * CGFloat(end - start) - 2)
        }
        return max(2, totalWidth / CGFloat(max(1, route.shadeSegments.count)) - 2)
    }
}

struct ShadeTypeLegendItem: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
                .font(.custom("Plus Jakarta Sans", size: 10))
                .foregroundStyle(Color.labelSecondary)
        }
    }
}

struct ComfortBreakdownSection: View {
    let breakdown: [RouteLayerScore]

    var body: some View {
        DisclosureGroup {
            VStack(spacing: 10) {
                ForEach(breakdown) { layer in
                    HStack(spacing: 10) {
                        Text(layer.label)
                            .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                            .foregroundStyle(Color.labelPrimary)
                        Spacer()
                        Text(layer.contributionLabel.isEmpty ? "\(layer.score)" : layer.contributionLabel)
                            .font(.custom("Plus Jakarta Sans", size: 12))
                            .foregroundStyle(Color.labelSecondary)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("Comfort score breakdown")
                .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
        }
    }
}

struct RouteDetailSheet: View {
    let route: Route
    let onStartNavigation: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var comfortScore: Int {
        route.routeComfortScore ?? route.comfortScoreValue
    }

    private var comfortLabel: String {
        route.routeComfortLabel ?? "Comfortable"
    }

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.divider)
                .frame(width: 36, height: 4)  // fixed-dimension drag indicator
                .padding(.top, Spacing.sm)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(route.heroHeadline)
                            .font(.custom("Fraunces", size: 26).weight(.bold))
                            .foregroundStyle(Color.labelPrimary)
                            .lineSpacing(2)

                        HStack(spacing: 10) {
                            ComfortScorePill(score: comfortScore, label: comfortLabel)
                            Text(route.formattedDistance)
                                .font(.custom("Plus Jakarta Sans", size: 14))
                                .foregroundStyle(Color.labelSecondary)
                            Text("·").foregroundStyle(Color.labelSecondary)
                            Text(route.formattedDuration)
                                .font(.custom("Plus Jakarta Sans", size: 14))
                                .foregroundStyle(Color.labelSecondary)
                            ADAIndicator(isAccessible: route.adaAccessible, dataComplete: route.adaDataComplete)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)

                    if !route.classifications.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Why we recommend this route")
                                .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                                .foregroundStyle(Color.labelSecondary)
                                .textCase(.uppercase)
                                .tracking(0.4)
                                .padding(.horizontal, 20)

                            BadgeGrid(classifications: route.classifications)
                                .padding(.horizontal, 20)
                        }
                    }

                    Divider().padding(.horizontal, 20)

                    if route.avgShadePercent != nil {
                        ShadeTimelineStrip(route: route)
                            .padding(.horizontal, 20)
                        Divider().padding(.horizontal, 20)
                    }

                    if !route.layerBreakdown.isEmpty {
                        ComfortBreakdownSection(breakdown: route.layerBreakdown)
                            .padding(.horizontal, 20)
                    }

                    Spacer(minLength: 80)
                }
            }

            VStack(spacing: 0) {
                Divider()
                Button {
                    dismiss()
                    onStartNavigation()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "location.fill")
                        Text("Start Navigation")
                            .font(.custom("Plus Jakarta Sans", size: 17).weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color(hex: "#1A6E3A"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            }
            .background(Color.sheetBackground)
        }
        .background(Color.sheetBackground.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(20)
    }
}

struct DepartureTimePrompt: View {
    let onSetTime: (Date) -> Void
    @State private var showPicker = false
    @State private var selectedTime = Date()

    var body: some View {
        Button { showPicker = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.plus")
                    .font(.system(size: 12))
                Text("Change shade forecast time")
                    .font(.custom("Plus Jakarta Sans", size: 12))
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(hex: "#1A6E3A"))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(hex: "#1A6E3A").opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(hex: "#1A6E3A").opacity(0.20), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPicker) {
            DepartureTimePickerSheet(
                selectedDate: $selectedTime,
                onConfirm: { time in
                    onSetTime(time)
                    showPicker = false
                },
                onCancel: { showPicker = false }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
    }
}

struct BadgeStripSkeleton: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array([80.0, 110.0, 90.0].enumerated()), id: \.offset) { _, width in
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.divider)
                    .frame(width: width, height: 28)
                    .shimmer()
            }
        }
        .padding(.vertical, 4)
        .accessibilityLabel("Loading route badges")
    }
}

struct NextTurnIndicator: View {
    let instruction: String
    let distanceText: String
    let maneuverSymbol: String
    let shadeType: String?
    let currentShadePct: Double?

    private var isShadeAhead: Bool {
        (currentShadePct ?? 0) >= 45 || shadeType != nil
    }

    private var shadeAccentColor: Color {
        guard isShadeAhead else { return Color(hex: "#1A6E3A") }
        return Color.shadeTypeColor(shadeType, shadePercent: currentShadePct)
    }

    private var brightMapsGreen: Color {
        Color(hex: "#1A6E3A")
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(shadeAccentColor)
                    .frame(width: 64, height: 64)
                Image(systemName: maneuverSymbol)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(instruction)
                    .font(.custom("Plus Jakarta Sans", size: 20).weight(.bold))
                    .foregroundStyle(Color.forestGreenLight)
                    .minimumScaleFactor(0.78)

                HStack(spacing: 6) {
                    Text(distanceText)
                        .font(.custom("Plus Jakarta Sans", size: 15).weight(.semibold))
                        .foregroundStyle(Color.forestGreenLight.opacity(0.82))

                    if isShadeAhead {
                        HStack(spacing: 3) {
                            Image(systemName: shadeType == "building" ? "building.2.fill" : "tree.fill")
                                .font(.system(size: 10))
                            Text("shade ahead")
                                .font(.custom("Plus Jakarta Sans", size: 12))
                        }
                        .foregroundStyle(shadeAccentColor.opacity(0.85))
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        // Adaptive: warm ivory in light mode, dark green in dark mode so the
        // green-tinted instruction text stays readable.
        .background(Color.adaptive(light: "#F7FAF5", dark: "#13241B").opacity(0.96), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(brightMapsGreen.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(instruction), \(distanceText)")
    }
}
