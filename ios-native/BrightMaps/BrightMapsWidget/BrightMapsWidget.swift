import Foundation
import WidgetKit
import SwiftUI

// MARK: - Timeline Entry

struct ComfortEntry: TimelineEntry {
    let date: Date
    let cityName: String
    let routeName: String
    let headline: String
    let subline: String
    let comfortScore: Int
    let comfortLabel: String
    let bestWalkWindow: String
    let navigationActive: Bool
    let nextInstruction: String
    let nextInstructionDistance: String
    let etaLabel: String
    let minutesRemaining: Int
    let shadeBuckets: [Double]
    let shadePercent: Int
    let shadeAvailable: Bool
    let shadeHourly: [ShadeHour]
    let conditionSummary: String
    let aqiValue: Int
    let aqiLabel: String
    let pollenLabel: String
    let pollenType: String
    let feelsLikeLabel: String
    let uvIndex: Int
    let windSpeedMph: Int
    let windDirection: String
    let humidityPercent: Int
    let stepsToday: Int?
    let activeCalories: Int?
    let healthAccessGranted: Bool
    let walkWindows: [WalkWindow]
}

struct ShadeHour: Identifiable {
    let id = UUID()
    let label: String
    let percent: Int
    let shadeType: Double
}

struct WalkWindow: Identifiable {
    let id = UUID()
    let label: String
    let score: Int
    let isBest: Bool
}

// MARK: - Provider

struct ComfortWidgetProvider: TimelineProvider {
    static let suiteName = "group.com.brightmaps.app"

    func placeholder(in context: Context) -> ComfortEntry {
        Self.previewEntry
    }

    func getSnapshot(in context: Context, completion: @escaping (ComfortEntry) -> Void) {
        completion(readEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ComfortEntry>) -> Void) {
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [readEntry()], policy: .after(nextUpdate)))
    }

    private func readEntry() -> ComfortEntry {
        let defaults = UserDefaults(suiteName: Self.suiteName) ?? .standard
        let active = defaults.bool(forKey: "widget_nav_active")
        let navScore = defaults.integer(forKey: "widget_nav_comfort_score")
        let storedScore = defaults.integer(forKey: "widget_comfort_score")
        let score = active ? max(1, navScore) : max(0, storedScore)
        let storedBuckets = (defaults.array(forKey: "widget_nav_shade_buckets") as? [Double])
            ?? (defaults.array(forKey: "widget_shade_buckets") as? [Double])
        let shadeAvailable = (defaults.object(forKey: "widget_nav_shade_available") as? Bool)
            ?? (defaults.object(forKey: "widget_shade_available") as? Bool)
            ?? !active
        let buckets = shadeAvailable
            ? (storedBuckets ?? [0.74, 0.68, 0.52, 0.44, 0.61, 0.80, 0.72, 0.57, 0.49, 0.63])
            : []
        let shadePct = shadeAvailable
            ? Int(
                (defaults.object(forKey: "widget_nav_current_shade_pct") as? Double)
                    ?? (defaults.object(forKey: "widget_shade_percent") as? Double)
                    ?? ((buckets.reduce(0, +) / Double(max(1, buckets.count))) * 100.0)
            )
            : 0
        let uv = Int((defaults.object(forKey: "widget_uvIndex") as? Double ?? 4).rounded())
        let humidity = defaults.integerValue(forKey: "widget_humidity_percent", default: 58)
        let wind = defaults.integerValue(forKey: "widget_wind_speed_mph", default: 7)
        let aqi = defaults.integerValue(forKey: "widget_aqi_value", default: 42)
        let bestWindow = defaults.string(forKey: "widget_bestWalkWindow") ?? "Best time: 6PM-8PM"

        return ComfortEntry(
            date: Date(),
            cityName: defaults.string(forKey: "widget_city") ?? "Atlanta",
            routeName: active
                ? (defaults.string(forKey: "widget_nav_destination") ?? "On route")
                : (defaults.string(forKey: "widget_route_name") ?? "Saved route"),
            headline: active
                ? (defaults.string(forKey: "widget_nav_condition_summary") ?? "Comfort live")
                : (defaults.string(forKey: "widget_headline") ?? "Comfort is ready"),
            subline: active
                ? (defaults.string(forKey: "widget_nav_next_instruction") ?? "Stay with your route")
                : (defaults.string(forKey: "widget_subline") ?? "Open BrightMaps for your next shaded route"),
            comfortScore: score > 0 ? score : 74,
            comfortLabel: active
                ? (defaults.string(forKey: "widget_nav_route_comfort_label") ?? "Live comfort")
                : (defaults.string(forKey: "widget_comfort_label") ?? "Comfortable"),
            bestWalkWindow: bestWindow,
            navigationActive: active,
            nextInstruction: defaults.string(forKey: "widget_nav_next_instruction") ?? "Continue on route",
            nextInstructionDistance: defaults.string(forKey: "widget_nav_next_instruction_distance") ?? "soon",
            etaLabel: defaults.string(forKey: "widget_nav_eta") ?? "",
            minutesRemaining: defaults.integer(forKey: "widget_nav_minutes_remaining"),
            shadeBuckets: buckets,
            shadePercent: max(0, min(100, shadePct)),
            shadeAvailable: shadeAvailable,
            shadeHourly: shadeAvailable ? Self.shadeHours(from: buckets) : [],
            conditionSummary: defaults.string(forKey: "widget_nav_condition_summary")
                ?? defaults.string(forKey: "widget_conditionSummary")
                ?? "Comfortable outside",
            aqiValue: aqi,
            aqiLabel: defaults.string(forKey: "widget_nav_aqi_label")
                ?? defaults.string(forKey: "widget_aqi_label")
                ?? "Good",
            pollenLabel: defaults.string(forKey: "widget_nav_pollen_label")
                ?? defaults.string(forKey: "widget_pollen_label")
                ?? "Low",
            pollenType: defaults.string(forKey: "widget_pollen_type") ?? "tree",
            feelsLikeLabel: defaults.string(forKey: "widget_nav_feels_like")
                ?? defaults.string(forKey: "widget_feels_like")
                ?? "Feels mild",
            uvIndex: max(0, min(11, uv)),
            windSpeedMph: max(0, wind),
            windDirection: defaults.string(forKey: "widget_wind_direction") ?? "NNW",
            humidityPercent: max(0, min(100, humidity)),
            stepsToday: defaults.optionalInt(forKey: "widget_steps_today"),
            activeCalories: defaults.optionalInt(forKey: "widget_active_calories"),
            healthAccessGranted: defaults.bool(forKey: "widget_health_authorized"),
            walkWindows: Self.walkWindows(bestWindow: bestWindow, score: score > 0 ? score : 74)
        )
    }

    private static func shadeHours(from buckets: [Double]) -> [ShadeHour] {
        let source = buckets.isEmpty ? [0.72, 0.68, 0.61, 0.55, 0.49, 0.58] : buckets
        let calendar = Calendar.current
        let now = Date()
        return (0..<6).map { offset in
            let date = calendar.date(byAdding: .hour, value: offset, to: now) ?? now
            let formatter = DateFormatter()
            formatter.dateFormat = offset == 0 ? "ha" : "ha"
            let shade = source[offset % source.count]
            return ShadeHour(
                label: formatter.string(from: date).lowercased(),
                percent: Int((shade * 100.0).rounded()),
                shadeType: shade
            )
        }
    }

    private static func walkWindows(bestWindow: String, score: Int) -> [WalkWindow] {
        let calendar = Calendar.current
        let now = Date()
        return (0..<5).map { offset in
            let date = calendar.date(byAdding: .hour, value: offset * 2, to: now) ?? now
            let formatter = DateFormatter()
            formatter.dateFormat = "ha"
            let generatedScore = max(45, min(96, score + (offset == 1 ? 8 : 2 - offset * 5)))
            return WalkWindow(
                label: offset == 1 ? bestWindow.replacingOccurrences(of: "Best time: ", with: "") : formatter.string(from: date).lowercased(),
                score: generatedScore,
                isBest: offset == 1
            )
        }
    }

    static let previewEntry = ComfortEntry(
        date: .now,
        cityName: "Atlanta",
        routeName: "Grant Park",
        headline: "Good shade today",
        subline: "Leave before late morning for best comfort",
        comfortScore: 78,
        comfortLabel: "Very comfortable",
        bestWalkWindow: "Best time: 6PM-8PM",
        navigationActive: true,
        nextInstruction: "Turn left on Peachtree",
        nextInstructionDistance: "200 ft",
        etaLabel: "3:47 PM",
        minutesRemaining: 12,
        shadeBuckets: [0.9, 0.82, 0.75, 0.7, 0.62, 0.55, 0.8, 0.86, 0.7, 0.66],
        shadePercent: 72,
        shadeAvailable: true,
        shadeHourly: shadeHours(from: [0.9, 0.82, 0.75, 0.7, 0.62, 0.55]),
        conditionSummary: "Good shade",
        aqiValue: 34,
        aqiLabel: "Good",
        pollenLabel: "Low",
        pollenType: "tree",
        feelsLikeLabel: "Feels 78F",
        uvIndex: 5,
        windSpeedMph: 7,
        windDirection: "NNW",
        humidityPercent: 58,
        stepsToday: 6420,
        activeCalories: 340,
        healthAccessGranted: true,
        walkWindows: walkWindows(bestWindow: "Best time: 6PM-8PM", score: 78)
    )
}

// MARK: - Widgets

struct BrightMapsWidget: Widget {
    let kind: String = "BrightMapsComfortWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            ComfortNowWidgetView(entry: entry)
                .containerBackground(Color(hex: "#1C3A2B"), for: .widget)
        }
        .configurationDisplayName("Comfort Now")
        .description("Current outdoor comfort for your home city.")
        .supportedFamilies([.systemSmall])
    }
}

struct ShadeForecastWidget: Widget {
    let kind: String = "BrightMapsShadeForecastWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            ShadeForecastWidgetView(entry: entry)
                .containerBackground(Color(hex: "#111A15"), for: .widget)
        }
        .configurationDisplayName("Shade Forecast")
        .description("Shade coverage for your pinned or recent route.")
        .supportedFamilies([.systemMedium])
    }
}

struct HealthComfortDashboardWidget: Widget {
    let kind: String = "BrightMapsHealthComfortWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            HealthComfortDashboardWidgetView(entry: entry)
                .containerBackground(Color(hex: "#111A15"), for: .widget)
        }
        .configurationDisplayName("Health + Comfort")
        .description("Steps, weather, pollen, and BrightMaps comfort in one view.")
        .supportedFamilies([.systemLarge])
    }
}

struct BestWalkWindowWidget: Widget {
    let kind: String = "BrightMapsBestWalkWindowWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            BestWalkWindowWidgetView(entry: entry)
                .containerBackground(Color(hex: "#F8F6EF"), for: .widget)
        }
        .configurationDisplayName("Best Walk Window")
        .description("The most comfortable time to walk today.")
        .supportedFamilies([.systemMedium])
    }
}

struct LiveNavigationWidget: Widget {
    let kind: String = "BrightMapsLiveNavigationWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            LiveNavigationWidgetView(entry: entry)
                .containerBackground(Color(hex: "#1C3A2B"), for: .widget)
        }
        .configurationDisplayName("Live Nav")
        .description("Next turn, comfort, and shade while navigation is active.")
        .supportedFamilies([.systemMedium])
    }
}

struct StandByComfortWidget: Widget {
    let kind: String = "BrightMapsStandByWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComfortWidgetProvider()) { entry in
            StandByComfortWidgetView(entry: entry)
                .containerBackground(Color(hex: "#111A15"), for: .widget)
        }
        .configurationDisplayName("BrightMaps StandBy")
        .description("Time, comfort, and best walking windows for StandBy.")
        .supportedFamilies([.systemLarge])
    }
}

// MARK: - Widget Views

private struct ComfortNowWidgetView: View {
    let entry: ComfortEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOW")
                .font(.custom("Plus Jakarta Sans", size: 10).weight(.semibold))
                .foregroundStyle(.white.opacity(0.42))
            Spacer(minLength: 0)
            Text("\(entry.comfortScore)")
                .font(.custom("Plus Jakarta Sans", size: 52).weight(.heavy))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.7)
            Text(entry.comfortLabel)
                .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                .foregroundStyle(Color(hex: "#9EE3B5"))
            Spacer(minLength: 0)
            Text("\(entry.cityName) - \(timeLabel(entry.date))")
                .font(.custom("Plus Jakarta Sans", size: 11).weight(.medium))
                .foregroundStyle(.white.opacity(0.42))
        }
        .padding(14)
        .widgetURL(URL(string: "brightmaps://forecast"))
    }
}

private struct ShadeForecastWidgetView: View {
    let entry: ComfortEntry

    var body: some View {
        Group {
            if entry.shadeAvailable {
                availableBody
            } else {
                unavailableBody
            }
        }
        .padding(14)
        .widgetURL(URL(string: "brightmaps://routes"))
    }

    private var availableBody: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("SHADE")
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.bold))
                    .foregroundStyle(.white.opacity(0.42))
                Spacer(minLength: 0)
                Text("\(entry.shadePercent)%")
                    .font(.custom("Plus Jakarta Sans", size: 40).weight(.heavy))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.75)
                Text(entry.routeName)
                    .font(.custom("Plus Jakarta Sans", size: 11).weight(.medium))
                    .foregroundStyle(.white.opacity(0.52))
            }
            .frame(width: 92, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                ShadeStripView(buckets: entry.shadeBuckets, height: 14, cornerRadius: 4)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(entry.shadeHourly) { hour in
                        VStack(spacing: 4) {
                            Circle()
                                .fill(shadeDotColor(hour.shadeType))
                                .frame(width: 8, height: 8)
                            Text("\(hour.percent)%")
                                .font(.custom("Plus Jakarta Sans", size: 10).weight(.semibold))
                                .foregroundStyle(.white)
                            Text(hour.label)
                                .font(.custom("Plus Jakarta Sans", size: 9))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var unavailableBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SHADE")
                .font(.custom("Plus Jakarta Sans", size: 10).weight(.bold))
                .foregroundStyle(.white.opacity(0.42))
            Spacer(minLength: 0)
            Text("Unavailable")
                .font(.custom("Plus Jakarta Sans", size: 26).weight(.heavy))
                .foregroundStyle(.white.opacity(0.86))
                .minimumScaleFactor(0.72)
            Text("No verified shade data for this route")
                .font(.custom("Plus Jakarta Sans", size: 11).weight(.medium))
                .foregroundStyle(.white.opacity(0.52))
        }
    }
}

private struct HealthComfortDashboardWidgetView: View {
    let entry: ComfortEntry
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                DashboardCell(icon: "figure.walk", value: healthValue(entry.stepsToday), label: "Steps")
                DashboardCell(icon: "flame.fill", value: healthValue(entry.activeCalories), label: "Active cal")
                DashboardCell(icon: "humidity.fill", value: "\(entry.humidityPercent)%", label: "Humidity")
                DashboardCell(icon: "sun.max.fill", value: "\(entry.uvIndex)", label: "UV")
                DashboardCell(icon: "wind", value: "\(entry.windSpeedMph) mph", label: entry.windDirection)
                DashboardCell(icon: "allergens", value: entry.pollenLabel, label: entry.pollenType)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(entry.comfortScore)")
                        .font(.custom("Plus Jakarta Sans", size: 28).weight(.heavy))
                        .foregroundStyle(Color(hex: "#9EE3B5"))
                    Text(entry.comfortLabel)
                        .font(.custom("Plus Jakarta Sans", size: 11).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("BEST WINDOW")
                        .font(.custom("Plus Jakarta Sans", size: 9).weight(.bold))
                        .foregroundStyle(.white.opacity(0.42))
                    Text(entry.bestWalkWindow.replacingOccurrences(of: "Best time: ", with: ""))
                        .font(.custom("Plus Jakarta Sans", size: 13).weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(hex: "#1C3A2B"), in: RoundedRectangle(cornerRadius: 14))
        }
        .padding(12)
        .widgetURL(URL(string: "brightmaps://health"))
    }

    private func healthValue(_ value: Int?) -> String {
        guard entry.healthAccessGranted, let value else { return "--" }
        return value >= 1000 ? String(format: "%.1fk", Double(value) / 1000.0) : "\(value)"
    }
}

private struct BestWalkWindowWidgetView: View {
    let entry: ComfortEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Best time to walk")
                    .font(.custom("Plus Jakarta Sans", size: 11).weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: "#1C3A2B"), in: RoundedRectangle(cornerRadius: 8))
                Spacer()
                Text(entry.cityName)
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.semibold))
                    .foregroundStyle(Color(hex: "#1C3A2B").opacity(0.65))
            }

            Text("\(entry.bestWalkWindow.replacingOccurrences(of: "Best time: ", with: "Leave at ")) - \(entry.shadePercent)% shaded")
                .font(.custom("Plus Jakarta Sans", size: 19).weight(.heavy))
                .foregroundStyle(Color(hex: "#111A15"))
                .minimumScaleFactor(0.82)

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(entry.walkWindows.enumerated()), id: \.offset) { _, window in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(window.isBest ? Color(hex: "#D4A843") : Color(hex: "#1C3A2B").opacity(0.40))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(window.isBest ? Color(hex: "#8A5A0A") : .clear, lineWidth: 1.5)
                            )
                            .frame(height: CGFloat(max(24, min(70, window.score))))
                        Text(window.label)
                            .font(.custom("Plus Jakarta Sans", size: 8).weight(.semibold))
                            .foregroundStyle(Color(hex: "#111A15").opacity(0.62))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(14)
        .widgetURL(URL(string: "brightmaps://forecast"))
    }
}

private struct LiveNavigationWidgetView: View {
    let entry: ComfortEntry

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.navigationActive ? entry.nextInstructionDistance : "READY")
                    .font(.custom("Plus Jakarta Sans", size: entry.navigationActive ? 30 : 24).weight(.heavy))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
                Text(entry.navigationActive ? entry.nextInstruction : "Start navigation in BrightMaps")
                    .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
                if entry.navigationActive {
                    Text(entry.etaLabel.isEmpty ? "\(entry.minutesRemaining) min" : entry.etaLabel)
                        .font(.custom("Plus Jakarta Sans", size: 10).weight(.medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            VStack(alignment: .trailing, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(entry.comfortScore)")
                        .font(.custom("Plus Jakarta Sans", size: 34).weight(.heavy))
                        .foregroundStyle(Color(hex: "#9EE3B5"))
                    Text("CPCS")
                        .font(.custom("Plus Jakarta Sans", size: 9).weight(.bold))
                        .foregroundStyle(.white.opacity(0.38))
                }
                if entry.shadeAvailable {
                    ShadeStripView(buckets: entry.shadeBuckets, height: 9, cornerRadius: 3)
                }
                Text(shadeWidgetStatusText(entry))
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(width: 130, alignment: .trailing)
        }
        .padding(14)
        .widgetURL(URL(string: "brightmaps://navigation"))
    }
}

private struct StandByComfortWidgetView: View {
    let entry: ComfortEntry

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(clockLabel(entry.date))
                        .font(.custom("Plus Jakarta Sans", size: 56).weight(.heavy))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.65)
                    Text(dateLabel(entry.date))
                        .font(.custom("Plus Jakarta Sans", size: 13).weight(.medium))
                        .foregroundStyle(.white.opacity(0.40))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(entry.comfortScore)")
                        .font(.custom("Plus Jakarta Sans", size: 38).weight(.heavy))
                        .foregroundStyle(Color(hex: "#9EE3B5"))
                    Text("comfortable outside")
                        .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("BEST WINDOWS TODAY")
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.bold))
                    .foregroundStyle(.white.opacity(0.35))
                HStack(spacing: 8) {
                    ForEach(entry.walkWindows) { window in
                        VStack(spacing: 5) {
                            Circle()
                                .fill(window.isBest ? Color(hex: "#D4A843") : comfortScoreColor(window.score))
                                .frame(width: window.isBest ? 11 : 8, height: window.isBest ? 11 : 8)
                            Text(window.label)
                                .font(.custom("Plus Jakarta Sans", size: 9).weight(.semibold))
                                .foregroundStyle(.white.opacity(window.isBest ? 0.88 : 0.45))
                            Text("\(window.score)")
                                .font(.custom("Plus Jakarta Sans", size: 12).weight(.bold))
                                .foregroundStyle(.white)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.white.opacity(window.isBest ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .padding(18)
        .widgetURL(URL(string: "brightmaps://forecast"))
    }
}

private struct DashboardCell: View {
    let icon: String
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(hex: "#9EE3B5"))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.custom("Plus Jakarta Sans", size: 17).weight(.heavy))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
                Text(label)
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Helpers

private func timeLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "h:mm a"
    return formatter.string(from: date)
}

private func clockLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "h:mm"
    return formatter.string(from: date)
}

private func dateLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "EEEE, MMM d"
    return formatter.string(from: date)
}

private func shadeWidgetStatusText(_ entry: ComfortEntry) -> String {
    guard entry.shadeAvailable else { return "Shade unavailable" }
    return entry.shadePercent >= 5 ? "\(entry.shadePercent)% shade ahead" : "Mostly sun ahead"
}

private func shadeDotColor(_ value: Double) -> Color {
    switch value {
    case 0.8...: return Color(hex: "#2D6A4F")
    case 0.6..<0.8: return Color(hex: "#3A7E8A")
    case 0.4..<0.6: return Color(hex: "#C68B2F")
    default: return Color(hex: "#E8D5A3")
    }
}

private extension UserDefaults {
    func integerValue(forKey key: String, default defaultValue: Int) -> Int {
        object(forKey: key) == nil ? defaultValue : integer(forKey: key)
    }

    func optionalInt(forKey key: String) -> Int? {
        guard object(forKey: key) != nil else { return nil }
        return integer(forKey: key)
    }
}

#Preview(as: .systemSmall) {
    BrightMapsWidget()
} timeline: {
    ComfortWidgetProvider.previewEntry
}

#Preview("Shade", as: .systemMedium) {
    ShadeForecastWidget()
} timeline: {
    ComfortWidgetProvider.previewEntry
}

#Preview("Health", as: .systemLarge) {
    HealthComfortDashboardWidget()
} timeline: {
    ComfortWidgetProvider.previewEntry
}
