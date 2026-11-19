import SwiftUI

struct NavigationWeatherWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.weather

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Weather")
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: navState.weatherSFSymbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color(hex: "#F0C060"))
                        .symbolRenderingMode(.hierarchical)
                    Text("\(Int(navState.temperatureFahrenheit.rounded()))°")
                        .font(.system(size: 29, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                }
                Text(deltaText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(deltaColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 6) {
                ComfortScoreBar(score: comfortScore10, compact: true)
                    .frame(width: 64)
                Text("\(comfortScore10)/10 comfort")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(navWidgetComfortColor(comfortScore100))
                if navState.peakHeatWindowActive {
                    Text(navState.peakHeatWindowLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: "#F0C060"))
                        .minimumScaleFactor(0.72)
                }
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Weather")

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: navState.weatherSFSymbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color(hex: "#F0C060"))
                    .symbolRenderingMode(.hierarchical)

                Text("\(Int(navState.temperatureFahrenheit.rounded()))°")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.70)
            }

            Text("Feels \(Int(navState.feelsLikeFahrenheit.rounded()))°")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(deltaColor)
                .contentTransition(.numericText())

            ComfortScoreBar(score: comfortScore10, compact: false)
                .padding(.top, 2)

            Spacer(minLength: 4)

            HStack(spacing: 10) {
                Label("UV \(navState.uvIndex)", systemImage: "sun.max")
                    .contentTransition(.numericText())
                Label("\(navState.humidity)%", systemImage: "humidity")
                    .contentTransition(.numericText())
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.60))
            .minimumScaleFactor(0.70)

            HStack(spacing: 8) {
                if let rain = navState.precipitationAlertMinutes {
                    Label("rain in \(rain)m", systemImage: "cloud.rain.fill")
                        .foregroundStyle(Color(hex: "#F0C060"))
                }
                Label(windText, systemImage: "wind")
                    .foregroundStyle(.white.opacity(0.55))
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .minimumScaleFactor(0.65)

            if navState.peakHeatWindowActive {
                Text(navState.peakHeatWindowLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: "#F0C060"))
            }

            Link(
                navState.weatherAttributionLabel,
                destination: URL(string: navState.weatherAttributionURL) ?? URL(string: "https://open-meteo.com/")!
            )
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var deltaText: String {
        let delta = Int((navState.feelsLikeFahrenheit - navState.temperatureFahrenheit).rounded())
        guard abs(delta) > 4 else { return "feels \(Int(navState.feelsLikeFahrenheit.rounded()))°" }
        return delta > 0 ? "feels +\(delta)°" : "feels \(delta)°"
    }

    private var deltaColor: Color {
        abs(navState.feelsLikeFahrenheit - navState.temperatureFahrenheit) > 4 ? Color(hex: "#F0C060") : .white.opacity(0.65)
    }

    private var comfortScore100: Int {
        navState.weatherComfortScore > 0 ? navState.weatherComfortScore : navState.walkingComfortScore * 10
    }

    private var comfortScore10: Int {
        max(1, min(10, Int((Double(comfortScore100) / 10.0).rounded())))
    }

    private var windText: String {
        let direction = navState.windDirectionLabel.isEmpty ? "" : " \(navState.windDirectionLabel)"
        return "\(Int(navState.windSpeedMPH.rounded())) mph\(direction)"
    }
}

#Preview("Weather Portrait") {
    return NavigationWeatherWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#3A2E10"))
}

#Preview("Weather Landscape") {
    return NavigationWeatherWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 140, height: 140)
        .background(Color(hex: "#3A2E10"))
}
