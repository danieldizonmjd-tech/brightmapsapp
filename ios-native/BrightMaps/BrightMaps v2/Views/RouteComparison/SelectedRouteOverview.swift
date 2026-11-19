import SwiftUI

// MARK: - SelectedRouteOverview
/// Compact route profile shown only after the user explicitly chooses a route.
struct SelectedRouteOverview: View {
    let route: Route
    let travelMode: TravelMode

    private var isBike: Bool { travelMode == .bicycling }
    private var title: String { isBike ? "Ride Overview" : "Walk Overview" }
    private var subtitle: String {
        isBike ? "Shade exposure and climb for this ride" : "Shade exposure and terrain for this walk"
    }
    private var accent: Color { isBike ? .safeGreen : .forestGreen }
    private var elevationFeet: [Double] {
        route.elevationProfile.map { $0.elevationMeters * 3.28084 }
    }
    private var shadedPercent: Int {
        if let summary = route.shadeSummary, summary.hasData {
            return summary.shadePercentage
        }
        if route.shadeSegments.isEmpty {
            return Int(route.shadeScore.rounded())
        }
        let avg = route.shadeSegments.map(\.shadePercent).reduce(0, +) / Double(route.shadeSegments.count)
        return Int(avg.rounded())
    }
    private var sunPercent: Int {
        max(0, 100 - shadedPercent)
    }
    private var maxGrade: Int {
        Int((route.elevationProfile.map { abs($0.grade) }.max() ?? 0).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isBike ? "bicycle.circle.fill" : "figure.walk.circle.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.brightSubhead.weight(.black))
                        .foregroundStyle(Color.labelPrimary)
                    Text(subtitle)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(route.durationMinutes.formattedDuration)
                        .font(.brightSubhead.weight(.black))
                        .monospacedDigit()
                        .foregroundStyle(Color.labelPrimary)
                    Text(String(format: "%.1f mi", route.distanceMiles))
                        .font(.brightNano.weight(.bold))
                        .foregroundStyle(Color.labelSecondary)
                }
            }

            RouteOverviewGraph(
                shadeSegments: route.shadeSegments,
                averageShadePercent: route.shadeScore,
                elevationsFeet: elevationFeet,
                accent: accent
            )
            .frame(height: 132)

            HStack(spacing: 0) {
                overviewMetric(
                    title: "Distance",
                    value: String(format: "%.1f mi", route.distanceMiles),
                    icon: "map.fill",
                    color: .pulseBlue
                )
                overviewDivider
                overviewMetric(
                    title: "Elevation",
                    value: "+\(route.elevationGainFt) ft",
                    icon: "mountain.2.fill",
                    color: .brightAmber
                )
                overviewDivider
                overviewMetric(
                    title: "Shade",
                    value: "\(shadedPercent)%",
                    icon: "leaf.fill",
                    color: .safeGreen
                )
            }

            // Composite breakdown for full-fusion routes; honest tier disclosure otherwise.
            ShadeBreakdownCard(route: route)
            if !route.showsCompositeShadeBreakdown {
                ShadeTierDisclosureView(route: route)
            }

            if (route.shadeSegments.isEmpty && route.shadeSummary?.hasData != true) || route.elevationProfile.count < 2 {
                HStack(spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text(pendingDataMessage)
                        .font(.brightNano.weight(.bold))
                        .minimumScaleFactor(0.78)
                }
                .foregroundStyle(Color.labelSecondary)
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.canopyGreen.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 12, x: 0, y: 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var pendingDataMessage: String {
        switch (route.shadeSegments.isEmpty, route.elevationProfile.count < 2) {
        case (true, true) where route.shadeSummary?.hasData == true:
            return "Elevation profile will appear shortly."
        case (true, false) where route.shadeSummary?.hasData == true:
            return ""
        case (true, true): return "Detailed shade segments and elevation profile will appear shortly."
        case (true, false): return "Detailed shade segment coloring will appear shortly."
        case (false, true): return "Elevation profile will appear shortly."
        case (false, false): return ""
        }
    }

    private var overviewDivider: some View {
        Rectangle()
            .fill(Color.labelTertiary.opacity(0.16))
            .frame(width: 1, height: 34)
    }

    private func overviewMetric(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title.uppercased())
                    .font(.brightNano.weight(.black))
                    .tracking(0.7)
            }
            .foregroundStyle(color)

            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(Color.labelPrimary)
                .monospacedDigit()
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}

private struct RouteOverviewGraph: View {
    let shadeSegments: [RouteShadeSegment]
    let averageShadePercent: Double
    let elevationsFeet: [Double]
    let accent: Color

    private var hasElevations: Bool { elevationsFeet.count >= 2 }
    private var hasShadeSegments: Bool { !shadeSegments.isEmpty }
    private var shadeValues: [Double] {
        if hasShadeSegments {
            return shadeSegments.map(\.shadePercent)
        }
        return [averageShadePercent]
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let shades = shadeValues

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.canopyGreen.opacity(0.045))

                shadeRibbon(values: shades, in: size)

                if hasElevations {
                    elevationPath(in: size)
                        .stroke(Color.white.opacity(0.96), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))

                    elevationPath(in: size)
                        .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.72))
                        .frame(height: 2)
                        .padding(.horizontal, 18)
                    Rectangle()
                        .fill(accent.opacity(0.84))
                        .frame(height: 2)
                        .padding(.horizontal, 18)
                }

                VStack {
                    Spacer()
                    HStack {
                        Label("Sun", systemImage: "sun.max.fill")
                            .foregroundStyle(Color.signalRed)
                        Spacer()
                        Label("Shade", systemImage: "leaf.fill")
                            .foregroundStyle(Color.safeGreen)
                    }
                    .font(.brightNano.weight(.black))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func elevationPath(in size: CGSize) -> Path {
        let minValue = elevationsFeet.min() ?? 0
        let maxValue = elevationsFeet.max() ?? minValue + 1
        let span = max(1, maxValue - minValue)
        let verticalPadding: CGFloat = 18
        let usableHeight = max(1, size.height - verticalPadding * 2 - 20)

        return Path { path in
            for (index, value) in elevationsFeet.enumerated() {
                let progress = CGFloat(index) / CGFloat(max(1, elevationsFeet.count - 1))
                let x = progress * size.width
                let normalized = CGFloat((value - minValue) / span)
                let y = verticalPadding + (1 - normalized) * usableHeight
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }

    private func shadeRuns(values: [Double]) -> [(start: Int, end: Int, shaded: Bool)] {
        guard !values.isEmpty else { return [] }
        var runs: [(start: Int, end: Int, shaded: Bool)] = []
        var start = 0
        var current = values[0] >= 50
        for index in values.indices.dropFirst() {
            let shaded = values[index] >= 50
            if shaded != current {
                runs.append((start, index - 1, current))
                start = index
                current = shaded
            }
        }
        runs.append((start, values.count - 1, current))
        return runs
    }

    private func shadeRibbon(values: [Double], in size: CGSize) -> some View {
        let displayValues = values.isEmpty ? [averageShadePercent] : values
        let runs = shadeRuns(values: displayValues)
        let width = max(1, size.width - 24)
        let count = CGFloat(max(1, displayValues.count))

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.82))
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                Rectangle()
                    .fill(run.shaded ? Color(hex: "#2D6A4F") : Color(hex: "#F5F0D0").opacity(0.5))
                    .opacity(hasShadeSegments ? 0.70 : 0.42)
                    .frame(
                        width: max(2, CGFloat(run.end - run.start + 1) / count * width),
                        height: 12
                    )
                    .offset(x: CGFloat(run.start) / count * width)
            }
        }
        .frame(width: width, height: 12)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.86), lineWidth: 1))
        .position(x: size.width / 2, y: size.height - 24)
    }
}

#Preview {
    SelectedRouteOverview(route: Route.sampleRoutes[0], travelMode: .walking)
        .padding()
        .background(Color.sheetBackground)
}
