import SwiftUI

// MARK: - EnvironmentRibbonView
/// Horizontal strip of segment comfort scores, auto-scrolls to the current segment.

struct EnvironmentRibbonView: View {
    let segments: [NavSegmentScore]
    let currentIndex: Int
    let mode: String

    @State private var selectedSegmentIndex: Int? = nil
    @State private var sheetItem: SegmentDetailItem? = nil

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { i, segment in
                        segmentBlock(segment: segment, index: i)
                    }
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, 4)
            }
            .frame(height: 52)
            .background(Color.cardBackground)
            .clipShape(Capsule())
            .shadow(color: ShadowToken.card.color, radius: 8, x: 0, y: 2)
            .onChange(of: currentIndex) { _, newIndex in
                guard newIndex < segments.count else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(segments[newIndex].id, anchor: .center)
                }
            }
            .onAppear {
                guard currentIndex < segments.count else { return }
                proxy.scrollTo(segments[currentIndex].id, anchor: .center)
            }
        }
        .sheet(item: $sheetItem) { item in
            segmentDetailSheet(item.segment, index: item.index)
        }
    }

    // MARK: - Segment block

    @ViewBuilder
    private func segmentBlock(segment: NavSegmentScore, index: Int) -> some View {
        let isCurrent = index == currentIndex
        let isPast    = index < currentIndex
        let comfort   = segment.comfortScore
        let blockColor = comfortColor(comfort)
        let blockWidth = segmentWidth(segment.distanceM)
        let blockHeight: CGFloat = isCurrent ? 36 : 28

        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(blockColor.opacity(isPast ? 0.4 : 1.0))
            .frame(width: blockWidth, height: blockHeight)
            .overlay {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(.white, lineWidth: 1.5)
                }
            }
            .id(segment.id)
            .onTapGesture {
                guard index < segments.count else { return }
                sheetItem = SegmentDetailItem(index: index, segment: segment)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isCurrent)
    }

    // MARK: - Detail sheet

    @ViewBuilder
    private func segmentDetailSheet(_ segment: NavSegmentScore, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Segment \(index + 1)")
                        .font(.brightSubhead)
                        .foregroundStyle(Color.labelPrimary)
                    Text("Dominant: \(segment.dominantScore.capitalized)")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
                Spacer()
                ZStack {
                    Circle()
                        .fill(comfortColor(segment.comfortScore).opacity(0.15))
                        .frame(width: 48, height: 48)
                    Text("\(Int(segment.comfortScore))")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(comfortColor(segment.comfortScore))
                }
            }

            Divider()

            HStack(spacing: 0) {
                scoreDetailChip("Shade", value: segment.displayValue(for: "shade"), color: .forestGreen,  symbol: "cloud.sun.fill")
                scoreDetailChip("AQI",   value: segment.displayValue(for: "aqi"), color: .skyBlue,      symbol: "wind")
                scoreDetailChip("Noise", value: segment.displayValue(for: "noise"), color: .warningAmber, symbol: "speaker.wave.2")
                scoreDetailChip("Green", value: segment.displayValue(for: "green"), color: .sageGreen,    symbol: "leaf.fill")
            }

            HStack(spacing: Spacing.md) {
                Label(String(format: "%.0f m", segment.distanceM), systemImage: "arrow.forward")
                Label(String(format: "%.0f sec", segment.durationS), systemImage: "clock")
            }
            .font(.brightCaption)
            .foregroundStyle(Color.labelSecondary)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.height(220)])
        .presentationDragIndicator(.visible)
    }

    private func scoreDetailChip(_ label: String, value: Int, color: Color, symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            Text("\(value)")
                .font(.brightSubhead)
                .fontWeight(.semibold)
                .foregroundStyle(color)
            Text(label)
                .font(.brightMicro)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Helpers

    private func segmentWidth(_ distanceM: Double) -> CGFloat {
        min(60, max(8, distanceM * 0.05))
    }

    private func comfortColor(_ score: Double) -> Color {
        score >= 70 ? .safeGreen : score >= 40 ? .warningAmber : .dangerRed
    }
}

// MARK: - Sheet binding helper

private struct SegmentDetailItem: Identifiable {
    let id = UUID()
    let index: Int
    let segment: NavSegmentScore
}

#Preview {
    let seg0 = NavSegmentScore(segmentId: "s0", distanceM: 100, durationS: 60,  scores: ["shade": 72, "aqi": 68, "noise": 60, "green": 75], dominantScore: "shade", geometry: nil)
    let seg1 = NavSegmentScore(segmentId: "s1", distanceM: 250, durationS: 150, scores: ["shade": 80, "aqi": 63, "noise": 55, "green": 81], dominantScore: "shade", geometry: nil)
    let seg2 = NavSegmentScore(segmentId: "s2", distanceM: 400, durationS: 240, scores: ["shade": 45, "aqi": 58, "noise": 70, "green": 55], dominantScore: "noise", geometry: nil)
    let seg3 = NavSegmentScore(segmentId: "s3", distanceM: 180, durationS: 108, scores: ["shade": 88, "aqi": 72, "noise": 48, "green": 90], dominantScore: "shade", geometry: nil)
    let seg4 = NavSegmentScore(segmentId: "s4", distanceM: 320, durationS: 192, scores: ["shade": 35, "aqi": 50, "noise": 80, "green": 40], dominantScore: "noise", geometry: nil)
    let seg5 = NavSegmentScore(segmentId: "s5", distanceM: 150, durationS: 90,  scores: ["shade": 60, "aqi": 65, "noise": 62, "green": 70], dominantScore: "shade", geometry: nil)
    let segments = [seg0, seg1, seg2, seg3, seg4, seg5]
    return EnvironmentRibbonView(segments: segments, currentIndex: 2, mode: "walking")
        .padding()
        .background(Color.sheetBackground)
}
