import SwiftUI

struct AirQualityWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    @State private var warningPulse = false
    let widgetType = NavWidgetType.airQuality

    var body: some View {
        Group {
            switch layoutMode {
            case .portrait: portraitBody
            case .landscape: landscapeBody
            }
        }
        .background {
            if navState.aqiValue > 100 {
                RoundedRectangle(cornerRadius: layoutMode == .portrait ? 16 : 20, style: .continuous)
                    .fill(Color(hex: "#7A1A1A").opacity(warningPulse ? 0.26 : 0.12))
                    .animation(.easeInOut(duration: 0.9).repeatCount(2, autoreverses: true), value: warningPulse)
                    .onAppear { warningPulse.toggle() }
            }
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Air")
                Text(navState.aqiValue > 0 ? "\(navState.aqiValue)" : "—")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: navState.aqiCategory.color))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("air quality")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 4) {
                submetric("PM2.5", value: String(format: "%.1f", navState.pm25), color: Color(hex: "#7CE0D8"))
                submetric("O3", value: "\(navState.ozoneValue)", color: Color(hex: "#A8D5B0"))
                submetric("pollen", value: navState.pollenLevel.label, color: Color(hex: "#F0C060"))
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                WidgetSmallLabel(text: "Air Quality")
                Spacer()
                Image(systemName: navState.aqiTrendUp ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(navState.aqiTrendUp ? Color(hex: "#EF9080") : Color(hex: "#5DCAA5"))
            }

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(navState.aqiValue > 0 ? "\(navState.aqiValue)" : "—")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: navState.aqiCategory.color))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("air")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 4) {
                metricRow("PM2.5", value: String(format: "%.1f", navState.pm25), color: Color(hex: "#7CE0D8"))
                metricRow("Ozone", value: "\(navState.ozoneValue)", color: Color(hex: "#A8D5B0"))
                metricRow("Pollen", value: navState.pollenLevel.label, color: Color(hex: "#F0C060"))
            }

            Text(navState.aqiValue > 100 ? "limit strenuous activity" : "ok to exercise outdoors")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func submetric(_ label: String, value: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
            Circle().fill(color).frame(width: 6, height: 6)
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
        }
        .minimumScaleFactor(0.7)
    }

    private func metricRow(_ label: String, value: String, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.52))
            Spacer()
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.78))
        }
    }
}
