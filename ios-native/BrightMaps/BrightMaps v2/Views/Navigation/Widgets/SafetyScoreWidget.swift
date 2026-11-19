import SwiftUI

struct SafetyScoreWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    @State private var warningPulse = false
    let widgetType = NavWidgetType.safetyScore

    var body: some View {
        Group {
            switch layoutMode {
            case .portrait: portraitBody
            case .landscape: landscapeBody
            }
        }
        .background {
            if navState.safetyScore > 0 && navState.safetyScore < 40 {
                RoundedRectangle(cornerRadius: layoutMode == .portrait ? 16 : 20, style: .continuous)
                    .fill(Color(hex: "#7A2A1A").opacity(warningPulse ? 0.28 : 0.12))
                    .animation(.easeInOut(duration: 0.8).repeatCount(2, autoreverses: true), value: warningPulse)
                    .onAppear { warningPulse.toggle() }
            }
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: navState.isNighttime ? "Night Safety" : "Safety")
                Text(navState.safetyScore > 0 ? "\(navState.safetyScore)" : "Live")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(safetyColor)
                    .contentTransition(.numericText())
                Text(verdict)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.64))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                safetyMiniLine(label: navState.isNighttime ? "light" : "lighting", value: navState.lightingQuality)
                safetyMiniLine(label: "traffic", value: navState.footTrafficLevel)
                safetyMiniLine(label: "sidewalk", value: navState.hasSidewalk ? "yes" : "no")
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: navState.isNighttime ? "Night Safety" : "Safety Score")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(navState.safetyScore > 0 ? "\(navState.safetyScore)" : "Live")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(safetyColor)
                    .contentTransition(.numericText())
                Text("/100")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
            }

            Text(verdict)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.70))

            Spacer(minLength: 4)

            safetyRow("lighting", value: navState.lightingQuality, color: lightingColor)
            safetyRow("foot traffic", value: navState.footTrafficLevel, color: Color(hex: "#A8D5B0"))
            safetyRow("sidewalk", value: navState.hasSidewalk ? "present" : "missing", color: navState.hasSidewalk ? Color(hex: "#5DCAA5") : Color(hex: "#EF9080"))

            HStack(spacing: 4) {
                if !navState.safetyAlertMessage.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .bold))
                }
                Text(alertText)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .minimumScaleFactor(0.65)
            }
            .foregroundStyle(navState.safetyAlertMessage.isEmpty ? .white.opacity(0.42) : Color(hex: "#F0C060"))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var verdict: String {
        navState.safetyVerdict.isEmpty ? "live safety" : navState.safetyVerdict
    }

    private var alertText: String {
        navState.safetyAlertMessage.isEmpty ? (navState.isNighttime ? "lighting weighted higher" : "block conditions live") : navState.safetyAlertMessage
    }

    private var safetyColor: Color {
        navWidgetComfortColor(navState.safetyScore)
    }

    private var lightingColor: Color {
        switch navState.lightingQuality.lowercased() {
        case "well-lit": return Color(hex: "#5DCAA5")
        case "partial": return Color(hex: "#F0C060")
        case "dim", "dark": return Color(hex: "#EF9080")
        default: return Color(hex: "#A8D5B0")
        }
    }

    private func safetyMiniLine(label: String, value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
            Text(value.isEmpty ? "live" : value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.76))
        }
        .minimumScaleFactor(0.65)
    }

    private func safetyRow(_ label: String, value: String, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
            Spacer()
            Text(value.isEmpty ? "live" : value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.72))
        }
    }
}
