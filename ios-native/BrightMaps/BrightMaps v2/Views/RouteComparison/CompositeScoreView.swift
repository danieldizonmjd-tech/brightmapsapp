import SwiftUI

/// Shows how each route comfort score contributes to the overall rating.
struct CompositeScoreView: View {

    struct LayerScore {
        var label: String
        var score: Float     // 0–1
        var weight: Float    // must sum to 1.0
        var color: Color
        var icon: String
        var available: Bool

        var weighted: Float { score * weight }
    }

    let layers: [LayerScore]

    private var composite: Float {
        layers.reduce(0) { $0 + $1.weighted }
    }

    private var verdict: String {
        switch composite {
        case 0.8...: return "Excellent"
        case 0.65..<0.8: return "Good"
        case 0.5..<0.65: return "Fair"
        case 0.35..<0.5: return "Moderate"
        default: return "Poor"
        }
    }

    private var verdictColor: Color { Color.scoreColor(for: composite) }

    @State private var animatedLayers: [Float]
    @State private var appeared = false

    init(layers: [LayerScore]) {
        self.layers = layers
        self._animatedLayers = State(initialValue: Array(repeating: 0, count: layers.count))
    }

    var body: some View {
        VStack(spacing: Spacing.md) {
            gaugeView
            legendGrid
        }
        .onAppear {
            for index in layers.indices {
                let delay = Double(index) * BrightMapsTheme.Anim.staggerStep
                withAnimation(BrightMapsTheme.Anim.reveal.delay(delay)) {
                    animatedLayers[index] = layers[index].score
                }
            }
            withAnimation(BrightMapsTheme.Anim.reveal.delay(0.15)) {
                appeared = true
            }
        }
    }

    // MARK: - Gauge

    private var gaugeView: some View {
        ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 12
                let stroke = StrokeStyle(lineWidth: 14, lineCap: .round)
                var startAngle: Double = -90

                for (index, layer) in layers.enumerated() {
                    let sweep = Double(layer.weight) * 330
                    let endAngle = startAngle + sweep - 2  // Leave a gap between layers.

                    func arc(endingAt angle: Double) -> Path {
                        var path = Path()
                        path.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(startAngle),
                            endAngle: .degrees(angle),
                            clockwise: false
                        )
                        return path
                    }

                    context.stroke(
                        arc(endingAt: endAngle),
                        with: .color(.gray.opacity(0.12)),
                        style: stroke
                    )

                    let fillSweep = (endAngle - startAngle) * Double(animatedScore(at: index))
                    if fillSweep > 0 {
                        let color = layer.available ? layer.color : .gray.opacity(0.3)
                        context.stroke(
                            arc(endingAt: startAngle + fillSweep),
                            with: .color(color),
                            style: stroke
                        )
                    }

                    startAngle += sweep
                }
            }

            VStack(spacing: 2) {
                Text("\(Int((composite * 100).rounded()))")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(appeared ? verdictColor : Color.labelTertiary)
                    .monospacedDigit()
                    .contentTransition(.numericText())

                Text(verdict)
                    .font(.brightMicro)
                    .foregroundStyle(verdictColor.opacity(0.8))
                    .opacity(appeared ? 1 : 0)
            }
        }
        .frame(width: 180, height: 180)
    }

    private func animatedScore(at index: Int) -> Float {
        animatedLayers.indices.contains(index) ? animatedLayers[index] : 0
    }

    private var legendGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(Array(layers.enumerated()), id: \.offset) { i, layer in
                LegendRow(layer: layer, animatedScore: animatedScore(at: i))
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 8)
                    .animation(BrightMapsTheme.Anim.reveal.delay(Double(i) * BrightMapsTheme.Anim.staggerStep + 0.2), value: appeared)
            }
        }
    }
}

// MARK: - LegendRow
private struct LegendRow: View {
    let layer: CompositeScoreView.LayerScore
    let animatedScore: Float

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: layer.icon)
                .font(.brightTiny)
                .foregroundStyle(layer.available ? layer.color : .gray)
                .frame(width: IconSize.xs)

            VStack(alignment: .leading, spacing: 1) {
                Text(layer.label)
                    .font(.brightNano)
                    .foregroundStyle(Color.labelSecondary)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.labelTertiary.opacity(0.12))
                            .frame(height: 3)
                        Capsule().fill(layer.available ? layer.color : Color.gray.opacity(0.3))
                            .frame(width: geo.size.width * CGFloat(animatedScore), height: 3)
                    }
                }
                .frame(height: 3)
            }

            Spacer(minLength: 0)

            if layer.available {
                Text("\(Int((animatedScore * 100).rounded()))%")
                    .font(.brightNano.weight(.semibold))
                    .foregroundStyle(layer.color)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } else {
                Image(systemName: "minus")
                    .font(.brightNano)
                    .foregroundStyle(Color.labelTertiary)
                    .shimmer()
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 6)
        .background(layer.color.opacity(layer.available ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(layer.available
            ? "\(layer.label): \(Int((animatedScore * 100).rounded())) percent"
            : "\(layer.label): unavailable")
    }
}

// MARK: - Convenience factory
extension CompositeScoreView {
    static func from(route: Route) -> CompositeScoreView {
        CompositeScoreView(layers: [
            .init(label: "Shade",     score: Float(route.shadeScore / 100),   weight: 0.30, color: .brightAmber,  icon: "sun.max.fill",      available: true),
            .init(label: "Safety",    score: route.safetyDataAvailable ? Float(route.safetyScore / 100) : 0, weight: 0.25, color: .safeGreen, icon: "shield.fill", available: route.safetyDataAvailable),
            .init(label: "Air",       score: Float(1 - route.aqiScore / 100), weight: 0.20, color: .skyBlue,      icon: "wind",               available: true),
            .init(label: "Weather",   score: 0.75,                            weight: 0.15, color: .sageGreen,    icon: "cloud.sun.fill",     available: false),
            .init(label: "Elevation", score: Float(max(0, 1 - Double(route.elevationGainFt) / 200.0)), weight: 0.10, color: .forestGreen, icon: "mountain.2.fill", available: true)
        ])
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.sheetBackground.ignoresSafeArea()
        VStack(spacing: 24) {
            CompositeScoreView.from(route: Route.sampleRoutes[0])
                .padding()
                .background(Color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .padding()
    }
}
