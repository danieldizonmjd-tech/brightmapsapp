import SwiftUI

// MARK: - ComfortHUDView
/// Animated circular gauge showing live comfort score, collapsible into per-layer breakdown.

struct ComfortHUDView: View {
    let score: Double
    @EnvironmentObject var appState: AppState

    @State private var isExpanded = false
    @State private var animatedScore: Double = 0

    var scoreColor: Color {
        score >= 70 ? .safeGreen : score >= 40 ? .warningAmber : .dangerRed
    }

    private var shadeScore: Double {
        appState.selectedRoute?.shadeScore ?? score
    }
    private var aqiScore: Double {
        100 - (appState.selectedRoute?.aqiScore ?? (100 - score))
    }
    private var noiseScore: Double {
        100 - (appState.selectedRoute?.noiseScore ?? (100 - score))
    }
    private var greenScore: Double {
        appState.selectedRoute?.greenScore ?? score
    }

    var body: some View {
        Group {
            if isExpanded {
                expandedView
            } else {
                collapsedView
            }
        }
        .onAppear {
            withAnimation(.spring(response: 1.0, dampingFraction: 0.7)) {
                animatedScore = score
            }
        }
        .onChange(of: score) { _, newScore in
            withAnimation(.spring(response: 1.0, dampingFraction: 0.7)) {
                animatedScore = newScore
            }
        }
    }

    // MARK: - Collapsed (70×70)

    private var collapsedView: some View {
        ZStack {
            Circle()
                .stroke(Color.labelTertiary.opacity(0.2), lineWidth: 2)
                .frame(width: 62, height: 62)

            Circle()
                .trim(from: 0, to: animatedScore / 100)
                .stroke(scoreColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 56, height: 56)
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 1.0, dampingFraction: 0.7), value: animatedScore)

            VStack(spacing: 0) {
                Text("\(Int(animatedScore))")
                    .font(.custom("Plus Jakarta Sans", size: 22).weight(.semibold))
                    .foregroundStyle(scoreColor)
                    .monospacedDigit()
                Text("COMFORT")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
        .frame(width: 70, height: 70)
        .background(Color.cardBackground)
        .clipShape(Circle())
        .shadow(color: ShadowToken.card.color, radius: 6, x: 0, y: 2)
        .onTapGesture {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                isExpanded = true
            }
        }
    }

    // MARK: - Expanded (160×160)

    private var expandedView: some View {
        VStack(spacing: Spacing.sm) {
            ZStack {
                Circle()
                    .stroke(Color.labelTertiary.opacity(0.15), lineWidth: 8)
                    .frame(width: 120, height: 120)

                // Shade — top (-90°)
                arcSegment(score: shadeScore, startDegrees: -90, color: Color.forestGreen)
                // AQI — right (0°)
                arcSegment(score: aqiScore, startDegrees: 0, color: Color.skyBlue)
                // Noise — bottom (90°)
                arcSegment(score: noiseScore, startDegrees: 90, color: Color.warningAmber)
                // Green — left (180°)
                arcSegment(score: greenScore, startDegrees: 180, color: Color.sageGreen)

                VStack(spacing: 1) {
                    Text("\(Int(animatedScore))")
                        .font(.custom("Plus Jakarta Sans", size: 26).weight(.semibold))
                        .foregroundStyle(scoreColor)
                        .monospacedDigit()
                    Text("COMFORT")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .frame(width: 120, height: 120)
            .padding(.top, Spacing.sm)

            HStack(spacing: 0) {
                scoreChip(symbol: "cloud.sun.fill", label: "Shade", value: shadeScore, color: .forestGreen)
                scoreChip(symbol: "wind",           label: "AQI",   value: aqiScore,   color: .skyBlue)
                scoreChip(symbol: "speaker.wave.2", label: "Noise", value: noiseScore, color: .warningAmber)
                scoreChip(symbol: "leaf.fill",      label: "Green", value: greenScore, color: .sageGreen)
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.bottom, Spacing.sm)
        }
        .frame(width: 164)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: ShadowToken.float.color, radius: 20, x: 0, y: 8)
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    isExpanded = false
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.labelTertiary)
            }
            .padding(8)
        }
    }

    // MARK: - Helpers

    private func arcSegment(score: Double, startDegrees: Double, color: Color) -> some View {
        // Each arc spans up to 80° of a 360° circle (= 0.222 trim fraction at score=100)
        let maxFraction = 80.0 / 360.0
        let clampedScore = min(100, max(0, score))
        let trimEnd = (clampedScore / 100.0) * maxFraction
        return Circle()
            .trim(from: 0, to: trimEnd)
            .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
            .frame(width: 112, height: 112)
            .rotationEffect(.degrees(startDegrees))
    }

    private func scoreChip(symbol: String, label: String, value: Double, color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
            Text("\(Int(value))")
                .font(.brightMicro)
                .foregroundStyle(Color.labelPrimary)
                .monospacedDigit()
            Text(label)
                .font(.brightMicro)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    let state = AppState()
    state.selectedRoute = Route.sampleRoutes[0]
    return ComfortHUDView(score: 72)
        .environmentObject(state)
        .padding()
        .background(Color.sheetBackground)
}
