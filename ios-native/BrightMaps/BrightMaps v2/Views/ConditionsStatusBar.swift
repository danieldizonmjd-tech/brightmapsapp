import SwiftUI

// MARK: - ConditionSlot
struct ConditionSlot: Identifiable {
    var id: String           // used as matchedGeometryEffect namespace key
    var icon: String
    var value: String
    var label: String
    var tint: Color
    var isPulsing: Bool      // true when value crosses warning threshold
    var deepLinkTarget: ActiveSheet?
}

// MARK: - ConditionsStatusBar
/// Persistent pill-shaped floating bar showing 5 live condition slots.
/// Tapping a slot deep-links to its detail sheet via matchedGeometryEffect.
struct ConditionsStatusBar: View {

    @EnvironmentObject var appState: AppState
    @Namespace private var ns

    private var slots: [ConditionSlot] {
        let weather = appState.weatherData
        let env     = appState.environmentConditions
        return [
            ConditionSlot(
                id: "shade",
                icon: "sun.max.fill",
                value: env.shadePercent > 0 ? "\(env.shadePercent)%" : "Live",
                label: "Shade",
                tint: env.shadePercent > 0 ? Color.scoreColor(for: Float(env.shadePercent) / 100) : Color.labelSecondary,
                isPulsing: false,
                deepLinkTarget: nil
            ),
            ConditionSlot(
                id: "aqi",
                icon: "wind",
                value: weather.aqiValue > 0 ? "AQI \(weather.aqiValue)" : "—",
                label: "Air",
                tint: weather.aqiValue > 0 ? aqiColor(weather.aqiValue) : Color.labelSecondary,
                isPulsing: weather.aqiValue > 100,
                deepLinkTarget: nil
            ),
            ConditionSlot(
                id: "weather",
                icon: weather.weatherIcon,
                value: "\(Int(weather.tempF.rounded()))°",
                label: "Temp",
                tint: weather.weatherIconColor,
                isPulsing: weather.tempF > 95,
                deepLinkTarget: nil
            ),
            ConditionSlot(
                id: "uv",
                icon: "sun.dust.fill",
                value: "UV \(Int(weather.uvIndex.rounded()))",
                label: "UV",
                tint: uvTint(weather.uvIndex),
                isPulsing: weather.uvIndex > 7,
                deepLinkTarget: nil
            ),
            ConditionSlot(
                id: "noise",
                icon: "speaker.wave.2.fill",
                value: env.noiseLevel,
                label: "Noise",
                tint: env.noiseLevel == "Low" ? .safeGreen : env.noiseLevel == "High" ? .dangerRed : .brightAmber,
                isPulsing: env.noiseLevel == "High",
                deepLinkTarget: nil
            )
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.element.id) { i, slot in
                slotView(slot, index: i)

                if i < slots.count - 1 {
                    Divider()
                        .frame(height: 20)
                        .opacity(0.25)
                }
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 6)
        .background(Color.cardBackground, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: ShadowToken.float.color, radius: 16, x: 0, y: 6)
    }

    // MARK: - Slot view

    private func slotView(_ slot: ConditionSlot, index: Int) -> some View {
        Button {
            if let target = slot.deepLinkTarget {
                withAnimation(BrightMapsTheme.Anim.spring) {
                    appState.activeSheet = target
                }
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: slot.icon)
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(slot.tint)
                    .if(slot.isPulsing) { v in
                        v.modifier(ThresholdPulseModifier(color: slot.tint))
                    }

                Text(slot.value)
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(slot.isPulsing ? slot.tint : Color.labelPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(minWidth: 44)
            .padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(slot.label): \(slot.value)")
    }

    // MARK: - Color helpers

    private func aqiColor(_ aqi: Int) -> Color {
        switch aqi {
        case 0..<50:   return .safeGreen
        case 50..<100: return .brightAmber
        default:       return .dangerRed
        }
    }

    private func uvTint(_ uv: Double) -> Color {
        switch uv {
        case 0..<3:  return .safeGreen
        case 3..<6:  return .brightAmber
        default:     return .dangerRed
        }
    }
}

// MARK: - ThresholdPulseModifier
/// Subtle scale + color pulse when a condition exceeds its warning threshold.
private struct ThresholdPulseModifier: ViewModifier {
    let color: Color
    @State private var phase = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(phase ? 1.15 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    phase = true
                }
            }
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.deepNavy.ignoresSafeArea()
        VStack {
            Spacer()
            ConditionsStatusBar()
                .padding(.horizontal)
            Spacer().frame(height: 40)
        }
    }
    .environmentObject(AppState())
}
