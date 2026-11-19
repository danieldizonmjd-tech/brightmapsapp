import SwiftUI
import Charts

// MARK: - ElevationPoint
struct ElevationPoint: Identifiable {
    let id = UUID()
    var distanceMi: Double   // cumulative distance along route
    var elevationFt: Double
    var shadeScore: Float    // 0–1
}

// MARK: - ElevationIntelligencePanel
/// Swift Charts elevation profile with shade band overlay and scrubbing.
struct ElevationIntelligencePanel: View {

    let points: [ElevationPoint]
    let route: Route

    @State private var scrubX: Double?       // scrubbed distance in miles
    @State private var appeared = false

    private var maxElev: Double { (points.map(\.elevationFt).max() ?? 0) + 20 }
    private var minElev: Double { (points.map(\.elevationFt).min() ?? 0) - 10 }

    private var maxDist: Double { points.last?.distanceMi ?? route.distanceMiles }

    private var scrubbedPoint: ElevationPoint? {
        guard let x = scrubX else { return nil }
        return points.min(by: { abs($0.distanceMi - x) < abs($1.distanceMi - x) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            headerRow
            chart
                .frame(height: 140)
                .opacity(appeared ? 1 : 0)
                .animation(BrightMapsTheme.Anim.reveal, value: appeared)
            gradeRow
        }
        .onAppear { withAnimation { appeared = true } }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack {
            Label("Elevation", systemImage: "mountain.2.fill")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("+\(route.elevationGainFt) ft gain")
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(Color.forestGreen)
                if let pt = scrubbedPoint {
                    Text(String(format: "%.1f mi · %d ft", pt.distanceMi, Int(pt.elevationFt)))
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: - Chart

    private var chart: some View {
        Chart {
            // Shade coverage band (secondary axis using fill opacity)
            ForEach(points) { pt in
                AreaMark(
                    x: .value("Distance", pt.distanceMi),
                    y: .value("Elevation", appeared ? pt.elevationFt : minElev)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.scoreColor(for: pt.shadeScore).opacity(0.25), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.catmullRom)
            }

            // Elevation line
            ForEach(points) { pt in
                LineMark(
                    x: .value("Distance", pt.distanceMi),
                    y: .value("Elevation", appeared ? pt.elevationFt : minElev)
                )
                .foregroundStyle(Color.forestGreen)
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }

            // Scrub indicator
            if let pt = scrubbedPoint {
                RuleMark(x: .value("Scrub", pt.distanceMi))
                    .foregroundStyle(Color.brightAmber.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .annotation(position: .top) {
                        Text("\(Int(pt.elevationFt)) ft")
                            .font(.brightNano.weight(.semibold))
                            .foregroundStyle(Color.brightAmber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.cardBackground.opacity(0.9))
                            .clipShape(Capsule())
                    }

                PointMark(
                    x: .value("Distance", pt.distanceMi),
                    y: .value("Elevation", pt.elevationFt)
                )
                .foregroundStyle(Color.brightAmber)
                .symbolSize(50)
            }
        }
        .chartXScale(domain: 0...max(0.1, maxDist))
        .chartYScale(domain: minElev...maxElev)
        .chartXAxis {
            AxisMarks(values: .stride(by: maxDist / 4)) { v in
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text(String(format: "%.1fmi", d))
                            .font(.brightNano)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .stride(by: max(10, (maxElev - minElev) / 4))) { v in
                AxisValueLabel {
                    if let e = v.as(Double.self) {
                        Text("\(Int(e))ft")
                            .font(.brightNano)
                    }
                }
                AxisGridLine()
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let localX = val.location.x - geo[proxy.plotFrame!].origin.x
                                if let dist: Double = proxy.value(atX: localX) {
                                    scrubX = dist
                                }
                            }
                            .onEnded { _ in
                                withAnimation(BrightMapsTheme.Anim.snap) { scrubX = nil }
                            }
                    )
            }
        }
    }

    // MARK: - Grade Annotations

    private var gradeRow: some View {
        HStack(spacing: Spacing.sm) {
            gradeChip(
                icon: "arrow.up.right",
                label: "Max Grade",
                value: maxGradeString,
                color: .forestGreen
            )
            gradeChip(
                icon: "arrow.down.right",
                label: "Descent",
                value: "\(route.elevationGainFt / 2) ft",   // stub — real descent needs full profile
                color: .sageGreen
            )
            gradeChip(
                icon: "figure.walk",
                label: "Effort",
                value: effortLabel,
                color: Color.scoreColor(for: 1 - Float(route.elevationGainFt) / 300.0)
            )
        }
    }

    private func gradeChip(icon: String, label: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.brightTiny)
                .foregroundStyle(color)
            Text(value)
                .font(.brightSmall.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
            Text(label)
                .font(.brightNano)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var maxGradeString: String {
        guard points.count >= 2 else { return "—" }
        var maxGrade = 0.0
        for i in 1..<points.count {
            let rise = points[i].elevationFt - points[i-1].elevationFt
            let run  = (points[i].distanceMi - points[i-1].distanceMi) * 5280.0
            if run > 0 { maxGrade = max(maxGrade, abs(rise / run) * 100) }
        }
        return String(format: "%.1f%%", maxGrade)
    }

    private var effortLabel: String {
        switch route.elevationGainFt {
        case 0..<50:   return "Easy"
        case 50..<120: return "Moderate"
        case 120..<250: return "Hard"
        default:       return "Strenuous"
        }
    }
}

// MARK: - Preview
#Preview {
    let route = Route.sampleRoutes[0]
    return ZStack {
        Color.sheetBackground.ignoresSafeArea()
        ElevationIntelligencePanel(
            points: [],
            route: route
        )
        .padding()
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .padding()
    }
}
