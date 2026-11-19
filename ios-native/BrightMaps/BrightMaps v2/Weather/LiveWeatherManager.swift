import Combine
import CoreLocation

@MainActor
final class LiveWeatherManager: ObservableObject {
    func fetchWeather(for location: CLLocation, navState: LiveNavState) async {
        guard let current = try? await BrightMapsAPI.fetchCurrentWeather(
            lat: location.coordinate.latitude,
            lng: location.coordinate.longitude
        ) else { return }

        navState.temperatureFahrenheit = current.temperatureF
        navState.feelsLikeFahrenheit = current.feelsLikeF ?? current.temperatureF
        if let humidity = current.humidityPercent {
            navState.humidity = humidity
        }
        navState.uvIndex = Int(current.uvIndex.rounded())
        if let wind = current.windSpeedMPH {
            navState.windSpeedMPH = wind
        }
        navState.weatherSFSymbol = weatherSymbol(for: current.weatherCode, isDay: current.isDay)
        if current.source == "google_weather" {
            navState.weatherAttributionLabel = "Source: Includes weather data from Google"
            navState.weatherAttributionURL = "https://developers.google.com/maps/documentation/weather/policies"
        } else {
            navState.weatherAttributionLabel = "Weather data: Open-Meteo"
            navState.weatherAttributionURL = "https://open-meteo.com/"
        }
        navState.weatherComfortScore = computeWeatherComfort(
            tempF: current.feelsLikeF ?? current.temperatureF,
            humidity: Double(current.humidityPercent ?? navState.humidity),
            uv: current.uvIndex,
            wind: current.windSpeedMPH ?? navState.windSpeedMPH
        )
        navState.walkingComfortScore = max(1, min(10, Int((Double(navState.weatherComfortScore) / 10.0).rounded())))
    }

    private func computeWeatherComfort(tempF: Double, humidity: Double, uv: Double, wind: Double) -> Int {

        let tempScore: Double = {
            switch tempF {
            case ..<40: return 30
            case 40..<55: return 65
            case 55..<72: return 100
            case 72..<85: return 75
            case 85..<95: return 40
            case 95..<105: return 15
            default: return 0
            }
        }()

        let humidityPenalty = humidity > 70 ? (humidity - 70) * 0.8 : 0
        let uvScore = max(0, 100 - uv * 10)
        let windBonus = tempF > 70 && wind > 5 && wind < 20 ? 8.0 : 0.0
        let tempComponent = tempScore * 0.4
        let uvComponent = uvScore * 0.3
        let humidityComponent = humidityPenalty * 0.2
        let raw = tempComponent + uvComponent - humidityComponent + windBonus

        return Int(min(100, max(0, raw)))
    }

    private func weatherSymbol(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return isDay ? "sun.max.fill" : "moon.fill"
        }
    }
}
