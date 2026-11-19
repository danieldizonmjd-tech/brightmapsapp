import SwiftUI
import CoreLocation

// MARK: - WeatherData model
struct WeatherData: Equatable {
    var tempF: Double
    var weatherCode: Int
    var isDay: Bool
    var aqiValue: Int
    var aqiLabel: String
    var uvIndex: Double

    static let placeholder = WeatherData(
        tempF: 72, weatherCode: 0, isDay: true,
        aqiValue: 0, aqiLabel: "Live", uvIndex: 5
    )

    var weatherIcon: String {
        switch weatherCode {
        case 0:        return isDay ? "sun.max.fill" : "moon.fill"
        case 1, 2:     return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3:        return "cloud.fill"
        case 45, 48:   return "cloud.fog.fill"
        case 51...57:  return "cloud.drizzle.fill"
        case 61...67:  return "cloud.rain.fill"
        case 71...77:  return "snowflake"
        case 80...82:  return "cloud.heavyrain.fill"
        case 95...99:  return "cloud.bolt.rain.fill"
        default:       return isDay ? "sun.max.fill" : "moon.fill"
        }
    }

    var weatherIconColor: Color {
        switch weatherCode {
        case 0:           return isDay ? .brightAmber : Color(white: 0.85)
        case 1, 2:        return isDay ? .uvOrange : Color(white: 0.7)
        case 3:           return Color(white: 0.6)
        case 45, 48:      return Color(white: 0.65)
        case 51...67, 80...82: return .rainBlue
        case 71...77:     return Color(white: 0.85)
        case 95...99:     return .stormBlue
        default:          return .brightAmber
        }
    }

    var aqiColor: Color {
        switch aqiValue {
        case 0...50:    return .safeGreen
        case 51...100:  return .brightAmber
        default:        return .dangerRed
        }
    }
}

// MARK: - WeatherWidget
struct WeatherWidget: View {
    var weather: WeatherData
    var onTap: () -> Void = {}

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: weather.weatherIcon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(weather.weatherIconColor)
                        .shadow(color: weather.weatherIconColor.opacity(0.36), radius: 5, x: 0, y: 2)
                        .accessibilityHidden(true)

                    Text("\(Int(weather.tempF.rounded()))°")
                        .font(.brightHeadline)
                        .foregroundStyle(.white)
                        .monospacedDigit()
                }

                Rectangle()
                    .fill(Color.white.opacity(0.20))
                    .frame(width: 1, height: 28)

                weatherMetric(title: "AQI", value: weather.aqiValue > 0 ? "\(weather.aqiValue)" : "—", tint: .white)
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 22)
                weatherMetric(title: "UV", value: "\(Int(weather.uvIndex.rounded()))", tint: .white)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.canopyGreen, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
    }

    private func weatherMetric(title: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
                .font(.brightNano.weight(.black))
                .tracking(1.0)
                .foregroundStyle(Color.white.opacity(0.62))
            Text(value)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(tint)
                .minimumScaleFactor(0.70)
        }
        .frame(minWidth: 44, alignment: .leading)
    }

    private func uvColor(_ uv: Double) -> Color {
        switch uv {
        case 0..<3:  return .safeGreen
        case 3..<6:  return .brightAmber
        default:     return .dangerRed
        }
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 16) {
        WeatherWidget(weather: .placeholder)
        WeatherWidget(weather: WeatherData(
            tempF: 58, weatherCode: 61, isDay: true,
            aqiValue: 95, aqiLabel: "Moderate", uvIndex: 2
        ))
        WeatherWidget(weather: WeatherData(
            tempF: 88, weatherCode: 0, isDay: true,
            aqiValue: 120, aqiLabel: "Sensitive", uvIndex: 9
        ))
    }
    .padding()
    .background(Color.gray.opacity(0.2))
}
