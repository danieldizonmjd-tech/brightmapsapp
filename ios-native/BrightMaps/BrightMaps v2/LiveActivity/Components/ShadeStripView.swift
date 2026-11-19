import SwiftUI

struct ShadeStripView: View {
    let buckets: [Double]
    let segments: [RouteShadeSegment]
    let height: CGFloat
    var cornerRadius: CGFloat
    var animated: Bool
    var showSourceLegend: Bool

    init(buckets: [Double], height: CGFloat, cornerRadius: CGFloat = 2) {
        self.buckets = buckets
        self.segments = []
        self.height = height
        self.cornerRadius = cornerRadius
        self.animated = false
        self.showSourceLegend = false
    }

    init(
        segments: [RouteShadeSegment],
        height: CGFloat,
        cornerRadius: CGFloat = 2,
        animated: Bool = true,
        showSourceLegend: Bool = false
    ) {
        self.buckets = []
        self.segments = segments
        self.height = height
        self.cornerRadius = cornerRadius
        self.animated = animated
        self.showSourceLegend = showSourceLegend
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if !segments.isEmpty {
                sourceStrip
                    .modifier(ShadeStripShimmer(animated: animated))
            } else {
                bucketStrip
            }

            if showSourceLegend, !presentTypes.isEmpty {
                sourceLegend
            }
        }
    }

    private var sourceStrip: some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(Array(segmentFractions.enumerated()), id: \.offset) { _, item in
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(item.type.color)
                        .frame(width: max(1, geo.size.width * item.fraction), height: height)
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var bucketStrip: some View {
        HStack(spacing: 1) {
            ForEach(Array(normalizedBuckets.enumerated()), id: \.offset) { index, bucket in
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(bucketColor(for: bucket))
                    .frame(height: height)
                    .animation(.easeInOut(duration: 0.4).delay(Double(index) * 0.03), value: bucket)
            }
        }
    }

    private var sourceLegend: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(presentTypes, id: \.self) { type in
                HStack(spacing: 4) {
                    Circle()
                        .fill(type.color)
                        .frame(width: 6, height: 6)
                    Text(type.label)
                        .font(.brightNano)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    private var normalizedBuckets: [Double] {
        buckets.isEmpty ? Array(repeating: 0.55, count: 10) : buckets.map { min(1, max(0, $0)) }
    }

    private var segmentFractions: [(fraction: Double, type: ShadeType)] {
        let lengthTotal = segments.compactMap(\.lengthMeters).filter { $0 > 0 }.reduce(0, +)
        let hasPctRanges = segments.contains { segment in
            guard let start = segment.startPct, let end = segment.endPct else { return false }
            return end > start
        }
        let weights = segments.map { segment -> Double in
            if lengthTotal > 0, let length = segment.lengthMeters, length > 0 {
                return length
            }
            if hasPctRanges, let start = segment.startPct, let end = segment.endPct, end > start {
                return end - start
            }
            return 1
        }
        let total = max(weights.reduce(0, +), 1)
        return zip(segments, weights).map { segment, weight in
            (fraction: max(0.004, weight / total), type: ShadeType.from(segment.effectiveShadeSource))
        }
    }

    private var presentTypes: [ShadeType] {
        var seen: [ShadeType] = []
        for item in segmentFractions {
            if !seen.contains(item.type) {
                seen.append(item.type)
            }
        }
        return seen
    }

    private func bucketColor(for value: Double) -> Color {
        switch value {
        case 0.8...: return .shadeTree
        case 0.6..<0.8: return .shadeCombined
        case 0.4..<0.6: return .shadeBuilding
        case 0.2..<0.4: return .shadeExposed
        default: return .shadeUnknown
        }
    }
}

private struct ShadeStripShimmer: ViewModifier {
    let animated: Bool
    @State private var offset: CGFloat = -0.6
    @State private var hasAnimated = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if animated {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0),
                                Color.white.opacity(0.28),
                                Color.white.opacity(0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: geo.size.width * 0.42)
                        .offset(x: offset * geo.size.width)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
            .onAppear {
                guard animated, !hasAnimated else { return }
                hasAnimated = true
                withAnimation(.easeInOut(duration: 0.85).delay(0.15)) {
                    offset = 1.15
                }
            }
    }
}

#Preview {
    ShadeStripView(buckets: [0.9, 0.8, 0.62, 0.44, 0.25, 0.1, 0.35, 0.7, 0.86, 0.55], height: 10)
        .padding()
}
