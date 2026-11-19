import CoreLocation
import Foundation

struct HourForecast: Codable, Identifiable, Equatable {
    let hour: Int
    let temp: Double
    let feelsLike: Double
    let humidity: Double
    let windSpeed: Double
    let windDirection: String
    let uvIndex: Int
    let aqi: Int
    let pollenCount: Int
    let shadePercent: Double
    let weatherSymbol: String
    let comfortScore: Int
    let modeScores: [String: Int]

    var id: Int { hour }

    enum CodingKeys: String, CodingKey {
        case hour
        case temp
        case feelsLike = "feels_like"
        case humidity
        case windSpeed = "wind_speed"
        case windDirection = "wind_direction"
        case uvIndex = "uv_index"
        case aqi
        case pollenCount = "pollen_count"
        case shadePercent = "shade_percent"
        case weatherSymbol = "weather_symbol"
        case comfortScore = "comfort_score"
        case modeScores = "mode_scores"
    }

    func score(for mode: WalkingForecastMode) -> Int {
        modeScores[mode.rawValue] ?? comfortScore
    }

    func projectedForDay(_ day: DayForecast) -> HourForecast {
        let daytimeWeight = hour >= 10 && hour <= 18 ? 1.0 : 0.82
        let targetTemp = hour < 12 ? day.loTemp + (day.hiTemp - day.loTemp) * 0.35 : day.hiTemp
        let adjustedScore = Int((Double(day.medianComfortScore) * daytimeWeight + Double(score(for: .walk)) * 0.18).rounded())
        let adjustedBikeScore = Int((Double(day.medianComfortScore) * 0.92 + Double(score(for: .bike)) * 0.20).rounded())
        return HourForecast(
            hour: hour,
            temp: targetTemp,
            feelsLike: targetTemp + max(0, humidity - 55) * 0.08,
            humidity: humidity,
            windSpeed: windSpeed,
            windDirection: windDirection,
            uvIndex: uvIndex,
            aqi: aqi,
            pollenCount: pollenCount,
            shadePercent: shadePercent,
            weatherSymbol: day.weatherSymbol,
            comfortScore: max(0, min(100, adjustedScore)),
            modeScores: [
                WalkingForecastMode.walk.rawValue: max(0, min(100, adjustedScore)),
                WalkingForecastMode.bike.rawValue: max(0, min(100, adjustedBikeScore))
            ]
        )
    }
}

struct ComfortWindow: Codable, Identifiable, Equatable {
    let startHour: Int
    let endHour: Int
    let score: Int
    let summary: String

    var id: String { "\(startHour)-\(endHour)-\(score)" }

    enum CodingKeys: String, CodingKey {
        case startHour = "start_hour"
        case endHour = "end_hour"
        case score
        case summary
    }
}

struct DayForecast: Codable, Identifiable, Equatable {
    let date: Date
    let hiTemp: Double
    let loTemp: Double
    let weatherSymbol: String
    let medianComfortScore: Int

    var id: Date { date }

    enum CodingKeys: String, CodingKey {
        case date
        case hiTemp = "hi_temp"
        case loTemp = "lo_temp"
        case weatherSymbol = "weather_symbol"
        case medianComfortScore = "median_comfort_score"
    }

    init(
        date: Date,
        hiTemp: Double,
        loTemp: Double,
        weatherSymbol: String,
        medianComfortScore: Int
    ) {
        self.date = date
        self.hiTemp = hiTemp
        self.loTemp = loTemp
        self.weatherSymbol = weatherSymbol
        self.medianComfortScore = medianComfortScore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let dateString = try container.decode(String.self, forKey: .date)
        self.date = Self.decodeDate(dateString)
        self.hiTemp = try container.decode(Double.self, forKey: .hiTemp)
        self.loTemp = try container.decode(Double.self, forKey: .loTemp)
        self.weatherSymbol = try container.decode(String.self, forKey: .weatherSymbol)
        self.medianComfortScore = try container.decode(Int.self, forKey: .medianComfortScore)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.dayFormatter.string(from: date), forKey: .date)
        try container.encode(hiTemp, forKey: .hiTemp)
        try container.encode(loTemp, forKey: .loTemp)
        try container.encode(weatherSymbol, forKey: .weatherSymbol)
        try container.encode(medianComfortScore, forKey: .medianComfortScore)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func decodeDate(_ value: String) -> Date {
        if let date = ISO8601DateFormatter().date(from: value) {
            return date
        }
        return dayFormatter.date(from: value) ?? Date()
    }
}

struct WalkingForecastPayload: Codable, Equatable {
    let locationName: String
    let hours: [HourForecast]
    let windows: [ComfortWindow]
    let week: [DayForecast]
    let activeAlert: String?

    enum CodingKeys: String, CodingKey {
        case locationName = "location_name"
        case hours
        case windows
        case week
        case activeAlert = "active_alert"
    }
}

extension WalkingForecastPayload {
    /// Keeps the selected/current forecast hour aligned with the live snapshot
    /// displayed in the map's weather control. Future hours remain forecast
    /// values rather than being overwritten with current observations.
    func synchronized(with weather: WeatherData) -> WalkingForecastPayload {
        guard weather != .placeholder else { return self }
        let currentHour = Calendar.current.component(.hour, from: Date())
        let synchronizedHours = hours.map { hour -> HourForecast in
            guard hour.hour == currentHour else { return hour }
            return HourForecast(
                hour: hour.hour,
                temp: weather.tempF,
                feelsLike: hour.feelsLike,
                humidity: hour.humidity,
                windSpeed: hour.windSpeed,
                windDirection: hour.windDirection,
                uvIndex: Int(weather.uvIndex.rounded()),
                aqi: weather.aqiValue > 0 ? weather.aqiValue : hour.aqi,
                pollenCount: hour.pollenCount,
                shadePercent: hour.shadePercent,
                weatherSymbol: weather.weatherIcon,
                comfortScore: hour.comfortScore,
                modeScores: hour.modeScores
            )
        }
        return WalkingForecastPayload(
            locationName: locationName,
            hours: synchronizedHours,
            windows: windows,
            week: week,
            activeAlert: activeAlert
        )
    }
}

enum WalkingForecastMode: String, CaseIterable, Identifiable {
    case walk
    case bike

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "Walk"
        case .bike: return "Bike"
        }
    }
}

actor WalkingForecastCache {
    static let shared = WalkingForecastCache()

    private struct Entry {
        let payload: WalkingForecastPayload
        let insertedAt: Date
    }

    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval = 30 * 60

    func payload(for key: String) -> WalkingForecastPayload? {
        guard let entry = entries[key] else { return nil }
        if Date().timeIntervalSince(entry.insertedAt) <= ttl {
            return entry.payload
        }
        entries.removeValue(forKey: key)
        return nil
    }

    func store(_ payload: WalkingForecastPayload, for key: String) {
        entries[key] = Entry(payload: payload, insertedAt: Date())
    }
}

private struct LegacyWalkingForecastPayload: Decodable {
    let hours: [LegacyHourForecast]
    let bestWindows: [LegacyComfortWindow]
    let daySummary: LegacyDaySummary?

    enum CodingKeys: String, CodingKey {
        case hours
        case bestWindows = "best_windows"
        case daySummary = "day_summary"
    }
}

private struct LegacyHourForecast: Decodable {
    let hour: Int
    let tempF: Double
    let feelsLikeF: Double
    let uvIndex: Double
    let precipProb: Int
    let cloudCover: Int
    let windMph: Double
    let weatherCode: Int
    let comfortScore: Int
    let shadeEstimate: Double

    enum CodingKeys: String, CodingKey {
        case hour
        case tempF = "temp_f"
        case feelsLikeF = "feels_like_f"
        case uvIndex = "uv_index"
        case precipProb = "precip_prob"
        case cloudCover = "cloud_cover"
        case windMph = "wind_mph"
        case weatherCode = "weather_code"
        case comfortScore = "comfort_score"
        case shadeEstimate = "shade_estimate"
    }
}

private struct LegacyComfortWindow: Decodable {
    let fromHour: Int
    let toHour: Int
    let avgComfort: Int
    let label: String

    enum CodingKeys: String, CodingKey {
        case fromHour = "from_hour"
        case toHour = "to_hour"
        case avgComfort = "avg_comfort"
        case label
    }
}

private struct LegacyDaySummary: Decodable {
    let maxTempF: Double?
    let maxUV: Double?
    let anyRain: Bool?

    enum CodingKeys: String, CodingKey {
        case maxTempF = "max_temp_f"
        case maxUV = "max_uv"
        case anyRain = "any_rain"
    }
}

private enum WalkingForecastAdapter {
    static func decode(_ data: Data) throws -> WalkingForecastPayload {
        let decoder = JSONDecoder()
        if let payload = try? decoder.decode(WalkingForecastPayload.self, from: data) {
            return payload
        }
        let legacy = try decoder.decode(LegacyWalkingForecastPayload.self, from: data)
        return adapt(legacy)
    }

    private static func adapt(_ legacy: LegacyWalkingForecastPayload) -> WalkingForecastPayload {
        let filteredHours = legacy.hours.filter { (6...21).contains($0.hour) }
        let hours = filteredHours.map { hour in
            let humidity = estimatedHumidity(fromCloudCover: hour.cloudCover, precipProbability: hour.precipProb)
            let shadePercent = max(0, min(100, hour.shadeEstimate * 100.0))
            let walkScore = hour.comfortScore
            let bikeScore = max(0, min(100, Int((Double(walkScore) - max(0, hour.windMph - 8) * 1.8 + max(0, hour.feelsLikeF - 88) * 0.45).rounded())))
            return HourForecast(
                hour: hour.hour,
                temp: hour.tempF,
                feelsLike: hour.feelsLikeF,
                humidity: humidity,
                windSpeed: hour.windMph,
                windDirection: "Variable",
                uvIndex: Int(hour.uvIndex.rounded()),
                aqi: 42,
                pollenCount: 2,
                shadePercent: shadePercent,
                weatherSymbol: symbol(for: hour.weatherCode, hour: hour.hour),
                comfortScore: walkScore,
                modeScores: [
                    WalkingForecastMode.walk.rawValue: walkScore,
                    WalkingForecastMode.bike.rawValue: bikeScore
                ]
            )
        }
        return WalkingForecastPayload(
            locationName: "Current area",
            hours: hours,
            windows: windows(from: legacy.bestWindows, hours: hours),
            week: week(from: hours),
            activeAlert: alert(from: legacy.daySummary)
        )
    }

    private static func windows(from legacyWindows: [LegacyComfortWindow], hours: [HourForecast]) -> [ComfortWindow] {
        let adapted = legacyWindows.map {
            ComfortWindow(
                startHour: $0.fromHour,
                endHour: $0.toHour,
                score: $0.avgComfort,
                summary: $0.label
            )
        }
        if !adapted.isEmpty { return Array(adapted.prefix(3)) }
        return Array(hours.sorted { $0.comfortScore > $1.comfortScore }.prefix(3).map {
            ComfortWindow(
                startHour: $0.hour,
                endHour: min(21, $0.hour + 1),
                score: $0.comfortScore,
                summary: "Best short window available"
            )
        })
    }

    private static func week(from hours: [HourForecast]) -> [DayForecast] {
        let scores = hours.filter { (10...18).contains($0.hour) }.map(\.comfortScore)
        let medianScore = scores.isEmpty ? 65 : scores.sorted()[scores.count / 2]
        let hi = hours.map(\.temp).max() ?? 72
        let lo = hours.map(\.temp).min() ?? 58
        let symbol = hours.first(where: { (10...16).contains($0.hour) })?.weatherSymbol ?? "cloud.sun.fill"
        return (0..<7).compactMap { offset in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) else { return nil }
            let adjustment = offset == 0 ? 0 : min(8, offset * 2)
            return DayForecast(
                date: date,
                hiTemp: hi,
                loTemp: lo,
                weatherSymbol: symbol,
                medianComfortScore: max(0, min(100, medianScore - adjustment))
            )
        }
    }

    private static func alert(from summary: LegacyDaySummary?) -> String? {
        guard let summary else { return nil }
        if let maxTemp = summary.maxTempF, maxTemp >= 92 {
            return "Heat builds later today. Walk earlier or choose a shaded route."
        }
        if let maxUV = summary.maxUV, maxUV >= 8 {
            return "UV is strong today. Shade and sun protection will matter."
        }
        if summary.anyRain == true {
            return "Rain is possible today. Check the drier windows before heading out."
        }
        return nil
    }

    private static func estimatedHumidity(fromCloudCover cloudCover: Int, precipProbability: Int) -> Double {
        Double(max(35, min(92, 48 + cloudCover / 3 + precipProbability / 5)))
    }

    private static func symbol(for weatherCode: Int, hour: Int) -> String {
        switch weatherCode {
        case 0, 1:
            return (6..<19).contains(hour) ? "sun.max.fill" : "moon.stars.fill"
        case 2, 3:
            return (6..<19).contains(hour) ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48:
            return "cloud.fog.fill"
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86:
            return "cloud.snow.fill"
        case 95, 96, 99:
            return "cloud.bolt.rain.fill"
        default:
            return "cloud.sun.fill"
        }
    }
}

extension BrightMapsAPI {
    static func fetchWalkingForecast(
        lat: Double,
        lng: Double,
        routeID: String? = nil,
        authToken: String? = nil
    ) async throws -> WalkingForecastPayload {
        let cacheKey = [
            String(format: "%.4f", lat),
            String(format: "%.4f", lng),
            routeID ?? "none"
        ].joined(separator: ":")
        if let cached = await WalkingForecastCache.shared.payload(for: cacheKey) {
            return cached
        }

        var lastError: Error?
        for baseURL in backendURLCandidates() {
            do {
                let payload = try await requestWalkingForecast(
                    baseURL: baseURL,
                    path: "/api/v1/forecast/walking",
                    lat: lat,
                    lng: lng,
                    routeID: routeID,
                    authToken: authToken
                )
                // The backend payload already contains the complete forecast.
                // A second WeatherKit request delayed first paint by up to
                // three seconds and fails outright when its entitlement is not
                // present in the installed provisioning profile.
                await WalkingForecastCache.shared.store(payload, for: cacheKey)
                return payload
            } catch {
                lastError = error
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    private static func requestWalkingForecast(
        baseURL: String,
        path: String,
        lat: Double,
        lng: Double,
        routeID: String?,
        authToken: String?
    ) async throws -> WalkingForecastPayload {
        guard var comps = URLComponents(string: "\(baseURL)\(path)") else {
            throw BrightMapsAPIError.invalidResponse
        }
        var queryItems: [URLQueryItem] = [
            .init(name: "lat", value: String(lat)),
            .init(name: "lng", value: String(lng))
        ]
        if let routeID, !routeID.isEmpty, path.contains("/v1/") {
            queryItems.append(.init(name: "route_id", value: routeID))
        }
        comps.queryItems = queryItems
        guard let url = comps.url else {
            throw BrightMapsAPIError.invalidResponse
        }

        let timeout: TimeInterval = baseURL.contains("railway.app") ? 15 : 7
        let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: timeout, authToken: authToken)
        #if DEBUG
        APIUsageTracker.shared.track(.weatherFetch)
        #endif
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw BrightMapsAPIError.invalidResponse
        }
        return try WalkingForecastAdapter.decode(data)
    }
}
