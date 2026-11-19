import Combine
import CoreLocation
import SwiftUI

private enum ForecastPalette {
    static let forest = Color.textPrimary
    static let green = Color.forestGreenLight
    static let midGreen = Color(hex: "#2D9B5A")
    static let amber = Color(hex: "#E8A020")
    static let brightAmber = Color(hex: "#F5C842")
    static let danger = Color(red: 0.74, green: 0.20, blue: 0.16)
    static let card = Color.surfaceCard
    static let page = Color.surfacePrimary
    static let border = Color.divider
    static let primaryText = Color.textPrimary
    static let secondaryText = Color.textSecondary

    static func comfort(_ score: Int) -> Color {
        if score >= 75 { return midGreen }
        if score >= 55 { return amber }
        return danger
    }

    static func severity(_ label: String) -> Color {
        switch label.lowercased() {
        case "good", "low", "cool", "shaded":
            return midGreen
        case "moderate", "mod", "warm", "mixed":
            return amber
        default:
            return danger
        }
    }
}

@MainActor
final class WalkingForecastViewModel: ObservableObject {
    @Published var payload: WalkingForecastPayload?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var mode: WalkingForecastMode = .walk
    @Published var selectedHour: Int?
    @Published var selectedDay: Date?
    @Published var municipalityName: String = ""
    private var activeLoadID = UUID()

    func load(
        lat: Double,
        lng: Double,
        routeID: String?,
        authToken: String?,
        currentWeather: WeatherData
    ) async {
        let loadID = UUID()
        activeLoadID = loadID
        isLoading = true
        errorMessage = nil
        do {
            let payload = try await BrightMapsAPI.fetchWalkingForecast(
                lat: lat,
                lng: lng,
                routeID: routeID,
                authToken: authToken
            )
            guard activeLoadID == loadID else { return }
            self.payload = payload.synchronized(with: currentWeather)
            self.selectedDay = payload.week.first?.date ?? Date()
            if selectedHour == nil {
                selectedHour = Calendar.current.component(.hour, from: Date())
            }
            // The forecast is complete at this point. Reverse geocoding is
            // presentation-only and can occasionally take several seconds;
            // it must not hold the entire screen in its loading state.
            isLoading = false
            let municipality = await Self.resolveMunicipality(lat: lat, lng: lng)
            guard activeLoadID == loadID else { return }
            self.municipalityName = municipality
        } catch {
            guard activeLoadID == loadID else { return }
            errorMessage = "Walking forecast is unavailable right now."
            isLoading = false
        }
    }

    func synchronize(with weather: WeatherData) {
        guard let payload else { return }
        self.payload = payload.synchronized(with: weather)
    }

    private static func resolveMunicipality(lat: Double, lng: Double) async -> String {
        let location = CLLocation(latitude: lat, longitude: lng)
        do {
            let placemarks = try await CLGeocoder().reverseGeocodeLocation(location)
            guard let placemark = placemarks.first else { return "" }
            return placemark.locality
                ?? placemark.subAdministrativeArea
                ?? placemark.administrativeArea
                ?? ""
        } catch {
            return ""
        }
    }

    var displayedHours: [HourForecast] {
        guard let payload else { return [] }
        let base = payload.hours.filter { (6...21).contains($0.hour) }
        guard let selectedDay,
              let day = payload.week.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selectedDay) }),
              let firstDay = payload.week.first?.date,
              !Calendar.current.isDate(day.date, inSameDayAs: firstDay) else {
            return base
        }
        return base.map { $0.projectedForDay(day) }
    }

    var activeHour: HourForecast? {
        let hour = selectedHour ?? Calendar.current.component(.hour, from: Date())
        return displayedHours.first(where: { $0.hour == hour }) ?? displayedHours.first
    }

    var currentHour: HourForecast? {
        let hour = Calendar.current.component(.hour, from: Date())
        return displayedHours.first(where: { $0.hour == hour }) ?? displayedHours.first
    }

    var activeScore: Int {
        activeHour?.score(for: mode) ?? 0
    }

    var activeAlertText: String? {
        guard let alert = payload?.activeAlert?.trimmingCharacters(in: .whitespacesAndNewlines),
              !alert.isEmpty else { return nil }
        return alert
    }

    var bestWindows: [ComfortWindow] {
        let hours = displayedHours
        guard !hours.isEmpty else { return payload?.windows ?? [] }
        let thresholds = [75, 65, 55]
        for threshold in thresholds {
            let windows = contiguousWindows(from: hours, threshold: threshold)
            if !windows.isEmpty { return Array(windows.prefix(3)) }
        }
        return Array(hours.sorted { $0.score(for: mode) > $1.score(for: mode) }.prefix(3).map {
            ComfortWindow(
                startHour: $0.hour,
                endHour: min(21, $0.hour + 1),
                score: $0.score(for: mode),
                summary: $0.score(for: mode) >= 75 ? "Best short window" : "Usable short window"
            )
        })
    }

    private func contiguousWindows(from hours: [HourForecast], threshold: Int) -> [ComfortWindow] {
        var windows: [ComfortWindow] = []
        var index = 0
        while index < hours.count {
            guard hours[index].score(for: mode) >= threshold else {
                index += 1
                continue
            }
            let start = index
            var end = index
            while end + 1 < hours.count, hours[end + 1].score(for: mode) >= threshold {
                end += 1
            }
            let block = Array(hours[start...end])
            if block.count >= 2 {
                let score = Int((Double(block.map { $0.score(for: mode) }.reduce(0, +)) / Double(block.count)).rounded())
                windows.append(ComfortWindow(
                    startHour: block.first?.hour ?? hours[start].hour,
                    endHour: (block.last?.hour ?? hours[end].hour) + 1,
                    score: score,
                    summary: windowSummary(score: score, startHour: block.first?.hour ?? hours[start].hour)
                ))
            }
            index = end + 1
        }
        return windows.sorted { $0.score > $1.score }
    }

    private func windowSummary(score: Int, startHour: Int) -> String {
        if score >= 82 { return startHour < 12 ? "Cooler, calmer morning comfort" : "Strong comfort window" }
        if score >= 68 { return "Good balance of shade and conditions" }
        return "Manageable, with a few weather caveats"
    }
}

struct WalkingForecastView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @StateObject private var viewModel = WalkingForecastViewModel()
    @Namespace private var hourNamespace

    private var coordinate: CLLocationCoordinate2D {
        appState.userLocation ?? appState.cameraPosition.coordinate
    }

    private var routeID: String? {
        appState.selectedRoute?.backendRouteID ?? appState.selectedRoute?.id.uuidString
    }

    private var hasAccess: Bool {
        FeatureGate.isEnabled(.walkingForecast)
    }

    var body: some View {
        NavigationStack {
            Group {
                if hasAccess {
                    forecastBody
                } else {
                    proGateView
                }
            }
            .background(ForecastPalette.page.ignoresSafeArea())
            .navigationTitle("Trip Forecast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                    }
                    .accessibilityLabel("Close forecast")
                }
            }
        }
        .task(id: "\(coordinate.latitude),\(coordinate.longitude),\(routeID ?? "none")") {
            guard hasAccess else { return }
            await viewModel.load(
                lat: coordinate.latitude,
                lng: coordinate.longitude,
                routeID: routeID,
                authToken: appState.sessionToken,
                currentWeather: appState.weatherData
            )
        }
        .onChange(of: appState.weatherData) { _, weather in
            viewModel.synchronize(with: weather)
        }
    }

    @ViewBuilder
    private var forecastBody: some View {
        if viewModel.isLoading {
            loadingSkeleton
        } else if let payload = viewModel.payload {
            forecastContent(payload)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "cloud.sun.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(ForecastPalette.amber)
                Text("Forecast unavailable")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Text(viewModel.errorMessage ?? "Try again in a moment.")
                    .font(.system(size: 14, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                Button("Try again") {
                    Task {
                        await viewModel.load(
                            lat: coordinate.latitude,
                            lng: coordinate.longitude,
                            routeID: routeID,
                            authToken: appState.sessionToken,
                            currentWeather: appState.weatherData
                        )
                    }
                }
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .buttonStyle(.borderedProminent)
                .tint(ForecastPalette.green)
            }
            .padding(24)
        }
    }

    private func forecastContent(_ payload: WalkingForecastPayload) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                ForecastHeroCard(
                    payload: payload,
                    hour: viewModel.activeHour,
                    mode: viewModel.mode,
                    municipalityName: viewModel.municipalityName
                )

                if let alert = viewModel.activeAlertText {
                    ForecastAlertBanner(
                        text: contextualAlert(alert),
                        routeName: routeName,
                        shadePercent: appState.selectedRoute?.shadeScore
                    )
                }

                ForecastModeSegmentedControl(selectedMode: $viewModel.mode)

                HourlyComfortTimelineCard(
                    hours: viewModel.displayedHours,
                    selectedHour: $viewModel.selectedHour,
                    mode: viewModel.mode,
                    namespace: hourNamespace
                )

                BestWindowsCard(
                    windows: viewModel.bestWindows,
                    onSelect: openWindow
                )

                if let current = viewModel.currentHour {
                    ComfortBreakdownCard(hour: current, mode: viewModel.mode)
                }

                SevenDayOutlookCard(
                    days: payload.week,
                    selectedDay: $viewModel.selectedDay
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 28)
            .animation(.easeInOut(duration: 0.25), value: viewModel.mode)
        }
    }

    private var routeName: String {
        appState.selectedRoute?.name
            ?? appState.selectedDestination?.name
            ?? "Your route"
    }

    private func contextualAlert(_ alert: String) -> String {
        guard let route = appState.selectedRoute else { return alert }
        let shade = Int(route.shadeScore.rounded())
        guard !alert.localizedCaseInsensitiveContains(routeName) else { return alert }
        return "\(alert) \(routeName) shade is \(shade)%."
    }

    private func openWindow(_ window: ComfortWindow) {
        let baseDay = viewModel.selectedDay ?? Date()
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: baseDay)
        comps.hour = window.startHour
        comps.minute = 0
        appState.departureDate = Calendar.current.date(from: comps)
        dismiss()
        if let destination = appState.selectedDestination {
            Task { await appState.fetchRoutes(to: destination.coordinate) }
        } else {
            withAnimation { appState.screenState = .search }
        }
    }

    private var loadingSkeleton: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 16)
                    .fill(ForecastPalette.card)
                    .frame(height: 190)
                RoundedRectangle(cornerRadius: 16)
                    .fill(ForecastPalette.card)
                    .frame(height: 210)
                RoundedRectangle(cornerRadius: 16)
                    .fill(ForecastPalette.card)
                    .frame(height: 170)
                RoundedRectangle(cornerRadius: 16)
                    .fill(ForecastPalette.card)
                    .frame(height: 260)
            }
            .padding(16)
            .redacted(reason: .placeholder)
        }
    }

    private var proGateView: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(ForecastPalette.amber)
            VStack(spacing: 6) {
                Text("Trip Forecast is a BrightMaps Pro feature")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("BrightMaps Pro shows the best walking and biking windows before you head out.")
                    .font(.system(size: 14, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                dismiss()
                PaywallCoordinator.shared.present()
            } label: {
                Text("View BrightMaps Pro")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(ForecastPalette.green, in: Capsule())
            }
            .padding(.top, 4)
        }
        .padding(24)
    }
}

private struct ForecastHeroCard: View {
    let payload: WalkingForecastPayload
    let hour: HourForecast?
    let mode: WalkingForecastMode
    let municipalityName: String

    private var score: Int { hour?.score(for: mode) ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Current Area")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                    if !municipalityName.isEmpty {
                        Text(municipalityName)
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(score)")
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .foregroundStyle(ForecastPalette.brightAmber)
                        .monospacedDigit()
                    Text("/100")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(headline)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subline)
                    .font(.system(size: 14, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill("Temp", value: hour.map { "\(Int($0.temp.rounded()))°" } ?? "--", tint: .white)
                    pill("Humidity", value: hour.map { "\(Int($0.humidity.rounded()))%" } ?? "--", tint: .white)
                    pill("Wind", value: hour.map { "\(Int($0.windSpeed.rounded())) mph" } ?? "--", tint: windTint)
                    pill("UV", value: hour.map { "\($0.uvIndex)" } ?? "--", tint: uvTint)
                    pill("Pollen", value: pollenLabel, tint: pollenTint)
                    pill("AQI", value: aqiLabel, tint: aqiTint)
                }
            }
        }
        .padding(18)
        .background {
            routeCardSurface
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    private var routeCardSurface: some View {
        ZStack {
            Color.canopyGreen
            Rectangle()
                .fill(Color.black.opacity(0.08))
            Circle()
                .fill(Color.electricGreen.opacity(0.08))
                .frame(width: 180, height: 180)
                .offset(x: 130, y: -86)
            Circle()
                .fill(Color.pulseBlue.opacity(0.06))
                .frame(width: 150, height: 150)
                .offset(x: -100, y: 82)
        }
    }

    private var headline: String {
        switch score {
        case 82...100: return mode == .walk ? "Good time to walk now" : "Good time to ride now"
        case 65...81: return "Comfortable window"
        case 50...64: return "Manageable with planning"
        default: return "Wait for an easier window"
        }
    }

    private var subline: String {
        guard let hour else { return "BrightMaps is checking live comfort conditions." }
        if score >= 75 {
            return "Shade, air, and weather are working in your favor."
        }
        if hour.uvIndex >= 8 {
            return "UV is strong; choose shade and cover up."
        }
        if hour.aqi > 100 {
            return "Air quality is reduced; a shorter route may feel better."
        }
        if hour.feelsLike >= 90 {
            return "Heat builds quickly; carry water and use shaded streets."
        }
        return "Conditions are mixed, but still workable with a careful route."
    }

    private var uvTint: Color {
        guard let uv = hour?.uvIndex else { return .white }
        return uv >= 6 ? ForecastPalette.brightAmber : .white
    }

    private var windTint: Color {
        guard let wind = hour?.windSpeed else { return .white }
        return wind >= 15 ? ForecastPalette.brightAmber : .white
    }

    private var pollenTint: Color {
        guard let pollen = hour?.pollenCount else { return .white }
        return pollen >= 4 ? ForecastPalette.brightAmber : .white
    }

    private var aqiTint: Color {
        guard let aqi = hour?.aqi else { return .white }
        return aqi > 100 ? ForecastPalette.brightAmber : .white
    }

    private var pollenLabel: String {
        guard let pollen = hour?.pollenCount else { return "--" }
        switch pollen {
        case 4...: return "High"
        case 3: return "Mod"
        case 1...2: return "Low"
        default: return "None"
        }
    }

    private var aqiLabel: String {
        guard let aqi = hour?.aqi else { return "--" }
        return aqi > 0 ? "\(aqi)" : "—"
    }

    private func pill(_ title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.62))
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.12), in: Capsule())
    }
}

private struct ForecastAlertBanner: View {
    let text: String
    let routeName: String
    let shadePercent: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(ForecastPalette.amber)
            Text(text)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(ForecastPalette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(ForecastPalette.amber.opacity(0.6), lineWidth: 0.5)
        )
    }
}

private struct ForecastModeSegmentedControl: View {
    @Binding var selectedMode: WalkingForecastMode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WalkingForecastMode.allCases) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        selectedMode = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(selectedMode == mode ? .white : ForecastPalette.green)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(selectedMode == mode ? ForecastPalette.green : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(ForecastPalette.card, in: Capsule())
        .overlay(Capsule().stroke(ForecastPalette.border, lineWidth: 0.5))
    }
}

private struct HourlyComfortTimelineCard: View {
    let hours: [HourForecast]
    @Binding var selectedHour: Int?
    let mode: WalkingForecastMode
    let namespace: Namespace.ID

    private var selected: HourForecast? {
        guard let selectedHour else { return nil }
        return hours.first(where: { $0.hour == selectedHour })
    }

    var body: some View {
        ForecastCard(title: "Hourly comfort") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(hours) { hour in
                        HourSlotView(
                            hour: hour,
                            mode: mode,
                            isSelected: selectedHour == hour.hour,
                            namespace: namespace
                        )
                        .onTapGesture {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                selectedHour = selectedHour == hour.hour ? nil : hour.hour
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if let selected {
                HourDetailGrid(hour: selected, mode: mode, namespace: namespace)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

private struct HourSlotView: View {
    let hour: HourForecast
    let mode: WalkingForecastMode
    let isSelected: Bool
    let namespace: Namespace.ID

    @State private var appeared = false

    private var score: Int { hour.score(for: mode) }
    private var color: Color { ForecastPalette.comfort(score) }
    private var barHeight: CGFloat { CGFloat(max(12, score)) * 0.78 }

    var body: some View {
        VStack(spacing: 7) {
            Text(hourLabel(hour.hour))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.secondaryText)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color(.systemGray5))
                    .frame(width: 18, height: 82)
                Capsule()
                    .fill(color)
                    .frame(width: 18, height: appeared ? barHeight : 8)
                    .animation(.spring(response: 0.65, dampingFraction: 0.82).delay(Double(hour.hour - 6) * 0.03), value: appeared)
            }
            Image(systemName: hour.weatherSymbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(color)
            Text("\(Int(hour.temp.rounded()))°")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.primaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(color.opacity(0.13))
                    .matchedGeometryEffect(id: "hour-\(hour.hour)", in: namespace)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? color.opacity(0.65) : Color.clear, lineWidth: 0.5)
        )
        .onAppear { appeared = true }
    }
}

private struct HourDetailGrid: View {
    let hour: HourForecast
    let mode: WalkingForecastMode
    let namespace: Namespace.ID

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            detail("Feels Like", "\(Int(hour.feelsLike.rounded()))°", "thermometer.medium")
            detail("Wind", "\(Int(hour.windSpeed.rounded())) mph \(hour.windDirection)", "wind")
            detail("Humidity", "\(Int(hour.humidity.rounded()))%", "humidity.fill")
            detail("UV", "\(hour.uvIndex)", "sun.max.fill")
            detail("Shade Cover", "\(Int(hour.shadePercent.rounded()))%", "tree.fill")
            detail("AQI", aqiLabel(hour.aqi), "aqi.medium")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(ForecastPalette.comfort(hour.score(for: mode)).opacity(0.08))
                .matchedGeometryEffect(id: "hour-\(hour.hour)", in: namespace, isSource: false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(ForecastPalette.border, lineWidth: 0.5)
        )
    }

    private func detail(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ForecastPalette.green)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(ForecastPalette.secondaryText)
                Text(value)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(ForecastPalette.primaryText)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(ForecastPalette.border, lineWidth: 0.5))
    }
}

private struct BestWindowsCard: View {
    let windows: [ComfortWindow]
    let onSelect: (ComfortWindow) -> Void

    var body: some View {
        ForecastCard(title: "Best windows") {
            VStack(spacing: 10) {
                ForEach(Array(windows.prefix(3).enumerated()), id: \.element.id) { _, window in
                    Button {
                        onSelect(window)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(ForecastPalette.comfort(window.score))
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(hourLabel(window.startHour)) - \(hourLabel(window.endHour))")
                                    .font(.system(size: 14, weight: .medium, design: .rounded))
                                    .foregroundStyle(ForecastPalette.primaryText)
                                Text(window.summary)
                                    .font(.system(size: 12, weight: .regular, design: .rounded))
                                    .foregroundStyle(ForecastPalette.secondaryText)
                                    .minimumScaleFactor(0.8)
                            }
                            Spacer()
                            Text("\(window.score)")
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                                .foregroundStyle(ForecastPalette.comfort(window.score))
                                .monospacedDigit()
                        }
                        .padding(12)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(ForecastPalette.border, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Use best window \(hourLabel(window.startHour)) to \(hourLabel(window.endHour))")
                }
            }
        }
    }
}

private struct ComfortBreakdownCard: View {
    let hour: HourForecast
    let mode: WalkingForecastMode

    var body: some View {
        ForecastCard(title: "Comfort breakdown - now") {
            VStack(spacing: 12) {
                ForEach(items) { item in
                    BreakdownRow(item: item)
                }
            }
        }
    }

    private var items: [BreakdownItem] {
        [
            .init(icon: "thermometer.sun.fill", title: "Heat Index", value: "\(Int(hour.feelsLike.rounded()))°", progress: heatProgress, badge: heatBadge),
            .init(icon: "humidity.fill", title: "Humidity", value: "\(Int(hour.humidity.rounded()))%", progress: inversePercent(hour.humidity), badge: humidityBadge),
            .init(icon: "wind", title: "Wind Effect", value: "\(Int(hour.windSpeed.rounded())) mph", progress: windProgress, badge: windBadge),
            .init(icon: "sun.max.fill", title: "UV Index", value: "\(hour.uvIndex)", progress: uvProgress, badge: uvBadge),
            .init(icon: "allergens", title: "Pollen", value: pollenValue, progress: pollenProgress, badge: pollenBadge),
            .init(icon: "aqi.medium", title: "Air Quality", value: aqiValue, progress: aqiProgress, badge: aqiBadge),
            .init(icon: "tree.fill", title: "Shade Cover", value: "\(Int(hour.shadePercent.rounded()))%", progress: hour.shadePercent / 100.0, badge: shadeBadge)
        ]
    }

    private func inversePercent(_ value: Double) -> Double { max(0, min(1, 1 - value / 100.0)) }
    private var heatProgress: Double { max(0, min(1, 1 - max(0, hour.feelsLike - 72) / 35)) }
    private var windProgress: Double { max(0, min(1, 1 - max(0, hour.windSpeed - (mode == .bike ? 8 : 14)) / 22)) }
    private var uvProgress: Double { max(0, min(1, 1 - Double(hour.uvIndex) / 11.0)) }
    private var pollenProgress: Double { max(0, min(1, 1 - Double(hour.pollenCount) / 5.0)) }
    private var aqiProgress: Double { max(0, min(1, 1 - Double(max(0, hour.aqi - 30)) / 150.0)) }
    private var heatBadge: String { hour.feelsLike >= 90 ? "High" : hour.feelsLike >= 82 ? "Mod" : "Good" }
    private var humidityBadge: String { hour.humidity >= 72 ? "High" : hour.humidity >= 58 ? "Mod" : "Good" }
    private var windBadge: String { hour.windSpeed >= (mode == .bike ? 16 : 22) ? "High" : hour.windSpeed >= (mode == .bike ? 10 : 15) ? "Mod" : "Good" }
    private var uvBadge: String { hour.uvIndex >= 8 ? "High" : hour.uvIndex >= 5 ? "Mod" : "Good" }
    private var pollenBadge: String { hour.pollenCount >= 4 ? "High" : hour.pollenCount >= 3 ? "Mod" : "Good" }
    private var aqiBadge: String { hour.aqi > 100 ? "High" : hour.aqi > 50 ? "Mod" : "Good" }
    private var shadeBadge: String { hour.shadePercent >= 65 ? "Good" : hour.shadePercent >= 35 ? "Mod" : "High" }
    private var pollenValue: String { hour.pollenCount >= 4 ? "High" : hour.pollenCount >= 3 ? "Moderate" : "Low" }
    private var aqiValue: String { hour.aqi > 100 ? "Poor" : hour.aqi > 50 ? "Moderate" : "Good" }
}

private struct BreakdownItem: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let value: String
    let progress: Double
    let badge: String
}

private struct BreakdownRow: View {
    let item: BreakdownItem
    @State private var appeared = false

    private var color: Color { ForecastPalette.severity(item.badge) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 20)
            Text(item.title)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.primaryText)
                .frame(width: 92, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemGray5))
                    Capsule()
                        .fill(color)
                        .frame(width: geo.size.width * (appeared ? max(0, min(1, item.progress)) : 0))
                        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: appeared)
                }
            }
            .frame(height: 8)
            Text(item.value)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.secondaryText)
                .frame(width: 54, alignment: .trailing)
                .minimumScaleFactor(0.72)
            Text(item.badge)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.12), in: Capsule())
                .frame(width: 52)
        }
        .onAppear { appeared = true }
    }
}

private struct SevenDayOutlookCard: View {
    let days: [DayForecast]
    @Binding var selectedDay: Date?

    var body: some View {
        ForecastCard(title: "7-day outlook") {
            VStack(spacing: 8) {
                ForEach(days) { day in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            selectedDay = day.date
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(dayName(day.date))
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(ForecastPalette.primaryText)
                                .frame(width: 38, alignment: .leading)
                            Image(systemName: day.weatherSymbol)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(ForecastPalette.comfort(day.medianComfortScore))
                                .frame(width: 24)
                            Text("\(Int(day.loTemp.rounded()))°-\(Int(day.hiTemp.rounded()))°")
                                .font(.system(size: 12, weight: .regular, design: .rounded))
                                .foregroundStyle(ForecastPalette.secondaryText)
                                .frame(width: 58, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color(.systemGray5))
                                    Capsule()
                                        .fill(ForecastPalette.comfort(day.medianComfortScore))
                                        .frame(width: geo.size.width * CGFloat(day.medianComfortScore) / 100.0)
                                }
                            }
                            .frame(height: 5)
                            Text("\(day.medianComfortScore)")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(ForecastPalette.comfort(day.medianComfortScore))
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(
                            Calendar.current.isDate(day.date, inSameDayAs: selectedDay ?? Date.distantPast)
                            ? ForecastPalette.green.opacity(0.08)
                            : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ForecastCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(ForecastPalette.primaryText)
            content
        }
        .padding(16)
        .background(ForecastPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(ForecastPalette.border, lineWidth: 0.5)
        )
    }
}

private func hourLabel(_ hour: Int) -> String {
    let normalized = (hour + 24) % 24
    if normalized == 0 { return "12 AM" }
    if normalized < 12 { return "\(normalized) AM" }
    if normalized == 12 { return "12 PM" }
    return "\(normalized - 12) PM"
}

private func dayName(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "E"
    return formatter.string(from: date)
}

private func aqiLabel(_ aqi: Int) -> String {
    aqi > 0 ? "\(aqi)" : "—"
}

#Preview {
    WalkingForecastView()
        .environmentObject(AppState())
}
