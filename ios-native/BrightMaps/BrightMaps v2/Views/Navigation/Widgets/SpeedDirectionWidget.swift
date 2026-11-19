import SwiftUI

struct SpeedDirectionWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.speedDirection

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Speed")
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text(String(format: "%.1f", navState.speedMPH))
                        .font(.system(size: 29, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("mph")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.60))
                }
                Text(navState.paceClassification)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(paceColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(.white.opacity(0.10))
                            .frame(width: 26, height: 26)
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(navState.headingDegrees))
                    }
                    Text(navState.cardinalDirection)
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
                SpeedHistorySparkline(values: navState.speedHistoryMPH, maxPoints: 6)
                    .frame(height: 16)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Speed")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(String(format: "%.1f", navState.speedMPH))
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.65)
                Text("mph")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.bottom, 2)
            }

            Text(navState.paceClassification)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(paceColor)

            SpeedHistorySparkline(values: navState.speedHistoryMPH, maxPoints: 6)
                .frame(height: 22)

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                CompassArc(headingDegrees: navState.headingDegrees)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(navState.cardinalDirection)
                        .font(.system(size: 14, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .contentTransition(.numericText())
                    Text(cadenceText)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var paceColor: Color {
        switch navState.paceClassification.lowercased() {
        case "slow": return Color(hex: "#F0C060")
        case "brisk", "fast": return Color(hex: "#5DCAA5")
        default: return Color(hex: "#A8D5B0")
        }
    }

    private var cadenceText: String {
        navState.cadenceStepsPerMin > 0 ? "\(navState.cadenceStepsPerMin) steps/min" : navState.detectedActivityMode.rawValue
    }
}

#Preview("Speed Portrait") {
    return SpeedDirectionWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#1E3040"))
}

#Preview("Speed Landscape") {
    return SpeedDirectionWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 140, height: 140)
        .background(Color(hex: "#1E3040"))
}
