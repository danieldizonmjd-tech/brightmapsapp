import SwiftUI

struct NavWidgetSpecCard: View {
    let widgetType: NavWidgetType
    @ObservedObject var navState: LiveNavState
    let layoutPreference: WidgetGridLayoutPreference

    private var isNarrow: Bool { layoutPreference == .fourNarrow || layoutPreference == .twoHalf }
    private var isFullWidth: Bool { layoutPreference == .oneWide }
    private var valueSize: CGFloat { isNarrow ? 34 : 42 }
    private var valueSuffixSize: CGFloat { isNarrow ? 17 : 21 }
    private var cardPadding: EdgeInsets {
        isNarrow
            ? EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
            : EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
    }

    var body: some View {
        Group {
            if isFullWidth {
                fullWidthBody
            } else {
                standardBody
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            labelText
            Spacer(minLength: 6)

            if widgetType == .speedDirection && !isNarrow {
                HStack(alignment: .center, spacing: 10) {
                    WindCompassView(degrees: windDirectionDegrees, size: 36)
                    VStack(alignment: .leading, spacing: 0) {
                        valueView
                        sublabelText
                    }
                }
            } else {
                valueView
                sublabelText
            }

            if !isNarrow {
                Spacer(minLength: 6)
                secondaryVisual
            }
        }
    }

    private var fullWidthBody: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                labelText
                Spacer(minLength: 4)
                fullWidthValueView
                sublabelText
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1)

            VStack(alignment: .leading, spacing: 10) {
                secondaryVisual
                    .frame(maxWidth: .infinity)
                miniStats
            }
            .frame(maxWidth: .infinity * 2, alignment: .leading)
        }
    }

    private var labelText: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.navWidgetLabel())
                .foregroundStyle(Color.white.opacity(0.40))
                .tracking(0.7)
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            // Apple Guideline 2.5.1: mark HealthKit-derived widgets right
            // where their value is shown, not only in Settings. Kept
            // visible enough to register on its own — the coach-mark
            // tooltip and onboarding text are the other two disclosure
            // layers, but this icon shouldn't depend on either firing.
            if widgetType.isHealthKitSourced {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .accessibilityLabel("Sourced from Apple Health")
            }
        }
    }

    private var sublabelText: some View {
        Text(sublabel)
            .font(.navWidgetSublabel())
            .foregroundStyle(Color.white.opacity(0.50))
            .brightSingleLineFit(minimumScale: BrightTextScale.compact)
    }

    @ViewBuilder
    private var valueView: some View {
        switch widgetType {
        case .comfortScore:
            Text("\(clamped(navState.comfortScore, 0, 100))")
                .font(.navWidgetValue(size: valueSize, weight: .heavy))
                .foregroundStyle(Color.navComfortValue)
                .contentTransition(.numericText())
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        case .shade:
            if navState.hasUsableShadeData {
                percentText(Int(navState.shadePercentRemaining.rounded()), color: Color.navShadeAheadValue)
            } else {
                unavailableValueText
            }
        case .weather:
            Text("\(clamped(navState.uvIndex, 0, 11))")
                .font(.navWidgetValue(size: valueSize, weight: .heavy))
                .foregroundStyle(uvValueColor)
                .contentTransition(.numericText())
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        case .transitPulse:
            stepsValueText
        case .safetyScore:
            heartRateValueText
        case .airQuality:
            Text(navState.aqiValue > 0 ? "\(navState.aqiValue)" : "--")
                .font(.navWidgetValue(size: valueSize, weight: .heavy))
                .foregroundStyle(aqiColor(navState.aqiValue))
                .contentTransition(.numericText())
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        case .speedDirection:
            suffixText(
                value: "\(Int(navState.windSpeedMPH.rounded()))",
                suffix: "mph",
                color: Color.navWindValue,
                suffixSize: 11
            )
        case .bikeSpeed:
            suffixText(
                value: bikeSpeedValue,
                suffix: "mph",
                color: Color.navBikeValue,
                suffixSize: 11
            )
        case .rideDistance:
            suffixText(
                value: rideDistanceValue,
                suffix: "mi",
                color: Color.navRideValue,
                suffixSize: 11
            )
        case .hydration:
            percentText(clamped(navState.humidity, 0, 100), color: Color.navHumidValue)
        case .greenCanopy:
            Text(pollenValue)
                .font(.navWidgetValue(size: isNarrow ? 28 : valueSize, weight: .heavy))
                .foregroundStyle(pollenValueColor)
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        case .elevationGrade:
            Text(elevationValue)
                .font(.navWidgetValue(size: valueSize, weight: .heavy))
                .foregroundStyle(elevationValueColor)
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        case .calories:
            if hasActiveCalories {
                Text("\(activeCalories)")
                    .font(.navWidgetValue(size: valueSize, weight: .heavy))
                    .foregroundStyle(Color.navCalValue)
                    .contentTransition(.numericText())
                    .brightSingleLineFit(minimumScale: BrightTextScale.dense)
            } else {
                unavailableValueText
            }
        case .sunAngle:
            Text("\(Int(navState.solarElevationDegrees.rounded()))")
                .font(.navWidgetValue(size: valueSize, weight: .heavy))
                .foregroundStyle(Color.navUVValue)
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        }
    }

    @ViewBuilder
    private var fullWidthValueView: some View {
        switch widgetType {
        case .comfortScore:
            Text("\(clamped(navState.comfortScore, 0, 100))")
                .font(.navWidgetValue(size: 68, weight: .black))
                .foregroundStyle(Color.navComfortValue)
                .tracking(0)
                .contentTransition(.numericText())
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        default:
            valueView
        }
    }

    @ViewBuilder
    private var secondaryVisual: some View {
        switch widgetType {
        case .comfortScore:
            ShadeSummaryStrip(
                treeFraction: navState.currentSegmentCanopyShadePct / 100,
                buildingFraction: navState.currentSegmentBuildingShadePct / 100,
                height: isFullWidth ? 8 : 6
            )
        case .shade:
            ShadeSegmentStrip(segments: navState.hasUsableShadeData ? navState.shadeSegments : [], height: 8)
        case .weather:
            UVBlockScale(index: navState.uvIndex)
        case .transitPulse:
            StepsHourlyChart(totalSteps: stepsToday)
        case .safetyScore:
            HeartRateSparkline(currentBPM: navState.heartRateBPM)
        case .airQuality:
            AQIArcGauge(aqi: navState.aqiValue, categoryLabel: navState.aqiValue > 0 ? "\(navState.aqiValue)" : "—")
        case .speedDirection:
            WindCompassView(degrees: windDirectionDegrees, size: isFullWidth ? 52 : 36)
        case .bikeSpeed:
            SpeedHistoryBars(values: navState.speedHistoryMPH, color: Color.navBikeValue)
                .frame(height: 30)
        case .rideDistance:
            RideProgressBar(
                completedMiles: navState.completedDistanceMiles,
                remainingMiles: navState.remainingDistanceMiles
            )
        case .hydration:
            HumidityFillBar(humidity: navState.humidity)
        case .greenCanopy:
            PollenDots(levelIndex: pollenLevelIndex)
        case .elevationGrade:
            ElevationChevronRow(grades: elevationGrades, scale: isFullWidth ? 1.4 : 1.0)
        case .calories:
            CalorieRing(calories: hasActiveCalories ? activeCalories : 0, goal: calorieGoal, size: isFullWidth ? 56 : 44)
        case .sunAngle:
            SunPositionDiagram(solarAzimuth: navState.solarAzimuthDegrees, userHeading: navState.headingDegrees)
                .frame(width: 44, height: 44)
        }
    }

    @ViewBuilder
    private var miniStats: some View {
        HStack(spacing: 8) {
            switch widgetType {
            case .comfortScore:
                MiniStat(label: "UV", value: "\(navState.uvIndex)", color: uvValueColor)
                MiniStat(label: "Wind", value: "\(Int(navState.windSpeedMPH.rounded())) mph", color: Color.navWindValue)
                MiniStat(label: "Pollen", value: pollenValue, color: pollenValueColor)
            case .shade:
                if navState.hasUsableShadeData {
                    MiniStat(label: "Tree", value: "\(Int(navState.shadeAheadCanopyPct.rounded()))%", color: Color.shadeTree)
                    MiniStat(label: "Building", value: "\(Int(navState.shadeAheadBuildingPct.rounded()))%", color: Color.shadeBuilding)
                    MiniStat(label: "Exposed", value: "\(exposedPercent)%", color: Color.shadeExposed)
                }
            case .weather:
                MiniStat(label: "Temp", value: "\(Int(navState.temperatureFahrenheit.rounded()))°", color: Color.navUVValue)
                MiniStat(label: "Feels", value: "\(Int(navState.feelsLikeFahrenheit.rounded()))°", color: Color.navUVHigh)
                MiniStat(label: "Humidity", value: "\(navState.humidity)%", color: Color.navHumidValue)
            case .transitPulse:
                MiniStat(label: "Pace", value: "\(hourlyStepPace)/hr", color: Color.navStepsBar)
                MiniStat(label: "Goal", value: "\(stepsGoal / 1000)k", color: Color.navStepsCur)
                MiniStat(label: "Done", value: "\(stepGoalPercent)%", color: Color.navStepsBar)
            case .safetyScore:
                MiniStat(label: "Zone", value: heartRateZoneLabel, color: heartRateColor)
                MiniStat(label: "Resting", value: "--", color: Color.white.opacity(0.45))
                MiniStat(label: "High", value: navState.heartRateBPM > 0 ? "\(max(navState.heartRateBPM, 118))" : "--", color: Color.navHRHigh)
            case .airQuality:
                Text(aqiGuidance)
                    .font(.navWidgetSublabel(size: 13))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            case .speedDirection:
                Text(navState.windSpeedMPH > 0 ? "gusts to \(Int((navState.windSpeedMPH * 1.6).rounded())) mph" : "wind calm")
                    .font(.navWidgetSublabel(size: 13))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            case .bikeSpeed:
                MiniStat(label: "Heading", value: navState.cardinalDirection, color: Color.navBikeValue)
                MiniStat(label: "Pace", value: navState.paceClassification, color: Color.navBikeValue.opacity(0.78))
                MiniStat(label: "GPS", value: navState.speedMPH > 0.5 ? "Live" : "Waiting", color: Color.white.opacity(0.55))
            case .rideDistance:
                MiniStat(label: "Done", value: "\(rideDistanceValue) mi", color: Color.navRideValue)
                MiniStat(label: "Left", value: "\(remainingDistanceValue) mi", color: Color.navRideValue.opacity(0.78))
                MiniStat(label: "Total", value: "\(totalRideDistanceValue) mi", color: Color.white.opacity(0.55))
            case .hydration:
                MiniStat(label: "Dew", value: "\(max(0, navState.humidity - 18))°", color: Color.navHumidValue)
                MiniStat(label: "Feels", value: "\(Int(navState.feelsLikeFahrenheit.rounded()))°", color: Color.navUVHigh)
                MiniStat(label: "Impact", value: humidityLabel, color: Color.navHumidFill)
            case .greenCanopy:
                // Google Pollen data only gives us one overall level, not a
                // real per-plant-type breakdown — showing separate Tree/
                // Grass/Weed numbers here previously meant two of the three
                // were just relabeled copies of the same overall value and
                // the third ("Weed") was a hardcoded "Low" that never
                // changed. Better to say what we actually know.
                Text(pollenGuidance)
                    .font(.navWidgetSublabel(size: 13))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            case .elevationGrade:
                MiniStat(label: "Max grade", value: "\(Int((elevationGrades.map { abs($0) }.max() ?? 0).rounded()))%", color: Color.navElevClimb)
                MiniStat(label: "Gain", value: "\(max(0, Int(navState.netElevationChangeFt.rounded()))) ft", color: Color.navElevClimb)
                MiniStat(label: "Down", value: "\(max(0, -Int(navState.netElevationChangeFt.rounded()))) ft", color: Color.navElevDescent)
            case .calories:
                Text(hasActiveCalories ? "\(calorieGoalPercent)% of goal" : "Apple Health required")
                    .font(.navWidgetSublabel(size: 13))
                    .foregroundStyle(Color.navCalValue)
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            case .sunAngle:
                EmptyView()
            }
        }
    }

    private var label: String {
        switch widgetType {
        case .comfortScore: return "COMFORT"
        case .shade:
            if !navState.hasUsableShadeData { return "SHADE DATA" }
            return navState.hasShadeAhead ? "SHADE AHEAD" : "LOW SHADE"
        case .weather: return "UV"
        case .transitPulse: return "STEPS"
        case .safetyScore: return "HEART RATE"
        case .airQuality: return "AIR QUALITY"
        case .speedDirection: return "WIND"
        case .bikeSpeed: return "BIKE SPEED"
        case .rideDistance: return "RIDE DIST"
        case .hydration: return "HUMIDITY"
        case .greenCanopy: return "POLLEN"
        case .elevationGrade: return "ELEVATION"
        case .calories: return "ACTIVE CAL"
        case .sunAngle: return "SUN"
        }
    }

    private var sublabel: String {
        switch widgetType {
        case .comfortScore:
            return navState.comfortBreakdown.verdict.isEmpty ? comfortLabel(for: navState.comfortScore) : navState.comfortBreakdown.verdict
        case .shade:
            guard navState.hasUsableShadeData else { return "unavailable" }
            if !navState.hasShadeAhead { return "mostly sun ahead" }
            if navState.nextShadedSegmentDistanceMiles > 0.03 {
                return "in \(distanceAheadText(navState.nextShadedSegmentDistanceMiles))"
            }
            return "current route"
        case .weather:
            return uvLabel
        case .transitPulse:
            return navState.healthKitAuthorized ? "of \(stepsGoal / 1000)k" : "Health access needed"
        case .safetyScore:
            return heartRateSublabel
        case .airQuality:
            return aqiLabel
        case .speedDirection:
            return "from \(navState.windDirectionLabel.isEmpty ? navState.cardinalDirection : navState.windDirectionLabel)"
        case .bikeSpeed:
            return navState.speedMPH > 0.5 ? navState.paceClassification : "waiting for GPS"
        case .rideDistance:
            return navState.completedDistanceMiles > 0 ? "completed" : "ride not started"
        case .hydration:
            return humidityLabel
        case .greenCanopy:
            return "\(navState.pollenLevel.label) risk"
        case .elevationGrade:
            return elevationSublabel
        case .calories:
            if !navState.healthKitAuthorized { return "Health access needed" }
            return hasActiveCalories ? "session active" : "waiting for Health"
        case .sunAngle:
            return navState.sunRelativeToHeading.advice
        }
    }

    private var stepsToday: Int {
        navState.healthKitAuthorized ? navState.healthKitStepsToday : 0
    }

    private var stepsGoal: Int { 10_000 }

    private var hourlyStepPace: Int {
        let hours = max(1, Calendar.current.component(.hour, from: Date()))
        return max(0, stepsToday / hours)
    }

    private var stepGoalPercent: Int {
        Int((Double(stepsToday) / Double(stepsGoal) * 100).rounded())
    }

    private var stepsValueText: some View {
        Group {
            if navState.healthKitAuthorized {
                suffixText(
                    value: stepsCompactValue.value,
                    suffix: stepsCompactValue.suffix,
                    color: .white,
                    suffixSize: 14
                )
            } else {
                Text("--")
                    .font(.navWidgetValue(size: valueSize, weight: .heavy))
                    .foregroundStyle(Color.white.opacity(0.30))
            }
        }
    }

    private var stepsCompactValue: (value: String, suffix: String) {
        if stepsToday >= 1000 {
            return (String(format: "%.1f", Double(stepsToday) / 1000.0), "k")
        }
        return ("\(stepsToday)", "")
    }

    private var heartRateRecent: Bool {
        navState.hasRecentHeartRateData
    }

    private var heartRateValueText: some View {
        Group {
            if heartRateRecent {
                suffixText(value: "\(navState.heartRateBPM)", suffix: "bpm", color: heartRateColor, suffixSize: 14)
            } else {
                Text("--")
                    .font(.navWidgetValue(size: valueSize, weight: .heavy))
                    .foregroundStyle(Color.white.opacity(0.30))
            }
        }
    }

    private var heartRateColor: Color {
        navState.heartRateBPM >= 101 ? Color.navHRHigh : Color.navHRNormal
    }

    private var heartRateSublabel: String {
        guard heartRateRecent else { return "no recent data" }
        switch navState.heartRateBPM {
        case ..<60: return "resting"
        case 60...100: return "normal"
        case 101...130: return "elevated"
        default: return "high"
        }
    }

    private var heartRateZoneLabel: String {
        navState.heartRateZoneLabel.isEmpty ? heartRateSublabel : navState.heartRateZoneLabel
    }

    private var activeCalories: Int {
        navState.healthKitSessionActiveEnergyCalories
    }

    private var hasActiveCalories: Bool {
        navState.hasHealthKitSessionEnergyData
    }

    private var calorieGoal: Int {
        max(navState.dailyCalorieGoal, 500)
    }

    private var calorieGoalPercent: Int {
        guard hasActiveCalories else { return 0 }
        return Int((Double(activeCalories) / Double(calorieGoal) * 100).rounded())
    }

    private var bikeSpeedValue: String {
        let speed = max(0, navState.speedMPH)
        if speed >= 10 { return "\(Int(speed.rounded()))" }
        return String(format: "%.1f", speed)
    }

    private var rideDistanceValue: String {
        distanceValue(navState.completedDistanceMiles)
    }

    private var remainingDistanceValue: String {
        distanceValue(navState.remainingDistanceMiles)
    }

    private var totalRideDistanceValue: String {
        distanceValue(navState.completedDistanceMiles + navState.remainingDistanceMiles)
    }

    private func distanceValue(_ miles: Double) -> String {
        let value = max(0, miles)
        if value < 1 { return String(format: "%.2f", value) }
        return String(format: "%.1f", value)
    }

    private var uvLabel: String {
        switch navState.uvIndex {
        case ...2: return "Low"
        case 3...5: return "Moderate"
        case 6...7: return "High"
        case 8...10: return "Very High"
        default: return "Extreme"
        }
    }

    private var uvValueColor: Color {
        switch navState.uvIndex {
        case ...5: return Color.navUVValue
        case 6...7: return Color.navUVHigh
        default: return Color.navUVExtreme
        }
    }

    private var aqiLabel: String {
        switch navState.aqiValue {
        case ...50: return "Good"
        case 51...100: return "Moderate"
        case 101...150: return "Sensitive"
        default: return "Unhealthy"
        }
    }

    private var aqiGuidance: String {
        switch navState.aqiValue {
        case ...100: return "Safe to walk"
        case 101...150: return "Limit exposure"
        default: return "Avoid outdoor activity"
        }
    }

    private var humidityLabel: String {
        switch navState.humidity {
        case ..<50: return "comfortable"
        case 50...65: return "noticeable"
        case 66...75: return "muggy"
        default: return "oppressive"
        }
    }

    private var pollenValue: String {
        navState.pollenLevel.label.capitalized
    }

    private var pollenGuidance: String {
        switch navState.pollenLevel {
        case .low: return "Fine for most allergy sufferers"
        case .moderate: return "Sensitive individuals may notice symptoms"
        case .high: return "Consider allergy meds before heading out"
        case .veryHigh: return "High irritation risk today"
        }
    }

    private var pollenLevelIndex: Int {
        switch navState.pollenLevel {
        case .low: return 1
        case .moderate: return 2
        case .high: return 3
        case .veryHigh: return 4
        }
    }

    private var pollenValueColor: Color {
        switch navState.pollenLevel {
        case .low, .moderate: return Color.navPollenText
        case .high: return Color.navUVHigh
        case .veryHigh: return Color.navHRHigh
        }
    }

    private var elevationValue: String {
        let value = Int(abs(navState.netElevationChangeFt).rounded())
        if value < 5 { return "0 ft" }
        return navState.netElevationChangeFt >= 0 ? "+\(value) ft" : "-\(value) ft"
    }

    private var elevationSublabel: String {
        if navState.netElevationChangeFt > 5 { return "gain ahead" }
        if navState.netElevationChangeFt < -5 { return "descent ahead" }
        return "flat ahead"
    }

    private var elevationValueColor: Color {
        if navState.netElevationChangeFt > 5 { return Color.navElevClimb }
        if navState.netElevationChangeFt < -5 { return Color.navElevDescent }
        return Color.white
    }

    private var elevationGrades: [Double] {
        let values = navState.elevationProfileAhead.prefix(8).map { value in
            abs(value) <= 1 ? value * 10 : value
        }
        if values.isEmpty {
            return Array(repeating: navState.currentGradePercent, count: 8)
        }
        return values + Array(repeating: values.last ?? 0, count: max(0, 8 - values.count))
    }

    private var exposedPercent: Int {
        let exposed = max(0, 100 - Int(navState.shadeAheadCanopyPct.rounded()) - Int(navState.shadeAheadBuildingPct.rounded()))
        return clamped(exposed, 0, 100)
    }

    private var windDirectionDegrees: Double {
        switch navState.windDirectionLabel.uppercased() {
        case "N": return 0
        case "NE": return 45
        case "E": return 90
        case "SE": return 135
        case "S": return 180
        case "SW": return 225
        case "W": return 270
        case "NW": return 315
        default: return navState.headingDegrees
        }
    }

    private func percentText(_ value: Int, color: Color) -> some View {
        suffixText(value: "\(value)", suffix: "%", color: color, suffixSize: valueSuffixSize)
    }

    private var unavailableValueText: some View {
        Text("--")
            .font(.navWidgetValue(size: valueSize, weight: .heavy))
            .foregroundStyle(Color.white.opacity(0.30))
            .brightSingleLineFit(minimumScale: BrightTextScale.dense)
    }

    private func suffixText(value: String, suffix: String, color: Color, suffixSize: CGFloat) -> some View {
        (Text(value).font(.navWidgetValue(size: valueSize, weight: .heavy))
            + Text(suffix).font(.navWidgetValue(size: suffixSize, weight: .medium)))
            .foregroundStyle(color)
            .brightSingleLineFit(minimumScale: BrightTextScale.dense)
    }

    private func distanceAheadText(_ miles: Double) -> String {
        if miles < 0.1 {
            return "\(max(25, Int((miles * 5280).rounded()))) ft"
        }
        return String(format: "%.1f mi", miles)
    }

    private func comfortLabel(for score: Int) -> String {
        switch score {
        case 85...: return "Exceptional"
        case 70..<85: return "Very comfortable"
        case 55..<70: return "Comfortable"
        case 40..<55: return "Moderate"
        case 25..<40: return "Uncomfortable"
        default: return "Avoid if possible"
        }
    }

    private func clamped(_ value: Int, _ minValue: Int, _ maxValue: Int) -> Int {
        min(max(value, minValue), maxValue)
    }
}

extension NavWidgetType {
    var navWidgetBackgroundColor: Color {
        switch self {
        case .comfortScore: return Color.navComfortBg
        case .shade: return Color.navShadeAheadBg
        case .weather: return Color.navUVBg
        case .transitPulse: return Color.navStepsBg
        case .safetyScore: return Color.navHRBg
        case .airQuality: return Color.navAQIBg
        case .speedDirection: return Color.navWindBg
        case .bikeSpeed: return Color.navBikeBg
        case .rideDistance: return Color.navRideBg
        case .hydration: return Color.navHumidBg
        case .greenCanopy: return Color.navPollenBg
        case .elevationGrade: return Color.navElevBg
        case .calories: return Color.navCalBg
        case .sunAngle: return Color.navUVBg
        }
    }

    var navWidgetValueColor: Color {
        switch self {
        case .comfortScore: return Color.navComfortValue
        case .shade: return Color.navShadeAheadValue
        case .weather: return Color.navUVValue
        case .transitPulse: return Color.navStepsBar
        case .safetyScore: return Color.navHRNormal
        case .airQuality: return Color.navAQIGood
        case .speedDirection: return Color.navWindValue
        case .bikeSpeed: return Color.navBikeValue
        case .rideDistance: return Color.navRideValue
        case .hydration: return Color.navHumidValue
        case .greenCanopy: return Color.navPollenValue
        case .elevationGrade: return Color.navElevClimb
        case .calories: return Color.navCalValue
        case .sunAngle: return Color.navUVValue
        }
    }
}

private struct ShadeSummaryStrip: View {
    let treeFraction: Double
    let buildingFraction: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let tree = max(0, min(1, treeFraction))
            let building = max(0, min(1 - tree, buildingFraction))
            let exposed = max(0, 1 - tree - building)
            HStack(spacing: 2) {
                Rectangle().fill(Color.shadeTree).frame(width: geo.size.width * tree)
                Rectangle().fill(Color.shadeBuilding).frame(width: geo.size.width * building)
                Rectangle().fill(Color.shadeExposed).frame(width: geo.size.width * exposed)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
        }
        .frame(height: height)
    }
}

private struct ShadeSegmentStrip: View {
    let segments: [Double]
    let height: CGFloat

    private var values: [Double] {
        Array(segments.prefix(14))
    }

    var body: some View {
        Group {
            if values.isEmpty {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 28)
                    }
            } else {
                HStack(spacing: 2) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        Rectangle()
                            .fill(shadeTypeColor(value))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
    }

    private func shadeTypeColor(_ value: Double) -> Color {
        switch value {
        case 75...: return Color.shadeTree
        case 50..<75: return Color.shadeCombined
        case 25..<50: return Color.shadeBuilding
        default: return Color.shadeExposed
        }
    }
}

private struct UVBlockScale: View {
    let index: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...11, id: \.self) { block in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(block <= index ? blockColor(block) : Color.white.opacity(0.12))
                    .frame(height: 16)
                    .overlay {
                        if block == index {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .stroke(Color.navUVValue, lineWidth: 2)
                        }
                    }
            }
        }
    }

    private func blockColor(_ block: Int) -> Color {
        switch block {
        case 1...2: return Color.navUVLow
        case 3...5: return Color.navUVValue
        case 6...7: return Color.navUVHigh
        default: return Color.navUVExtreme
        }
    }
}

private struct StepsHourlyChart: View {
    let totalSteps: Int

    private var hourlyCounts: [Int] {
        let base = max(40, totalSteps / 12)
        return [base / 3, base / 2, base, base * 2 / 3, base * 4 / 3, base, max(base / 2, totalSteps % max(base, 1))]
    }

    var body: some View {
        GeometryReader { geo in
            let maxCount = max(hourlyCounts.max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<7, id: \.self) { index in
                    let fraction = CGFloat(hourlyCounts[index]) / CGFloat(maxCount)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barColor(index))
                        .frame(height: max(4, geo.size.height * fraction))
                        .overlay {
                            if index == 6 {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .stroke(Color.navStepsCur, lineWidth: 1.5)
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 28)
    }

    private func barColor(_ index: Int) -> Color {
        if index == 6 { return Color.navStepsCur }
        if index == 5 { return Color.navStepsBar.opacity(0.60) }
        return Color.navStepsBar
    }
}

private struct SpeedHistoryBars: View {
    let values: [Double]
    let color: Color

    private var samples: [Double] {
        let clipped = Array(values.suffix(8))
        return clipped.isEmpty ? Array(repeating: 0, count: 8) : clipped
    }

    var body: some View {
        GeometryReader { geo in
            let maxSpeed = max(samples.max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, speed in
                    let fraction = CGFloat(max(0.08, min(1, speed / maxSpeed)))
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(index == samples.count - 1 ? color : color.opacity(0.55))
                        .frame(height: geo.size.height * fraction)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

private struct RideProgressBar: View {
    let completedMiles: Double
    let remainingMiles: Double

    private var fraction: Double {
        let completed = max(0, completedMiles)
        let total = completed + max(0, remainingMiles)
        guard total > 0 else { return 0 }
        return min(1, max(0, completed / total))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.navRideValue)
                    .frame(width: max(8, geo.size.width * fraction))
            }
        }
        .frame(height: 8)
    }
}

private struct HeartRateSparkline: View {
    let currentBPM: Int

    private var readings: [Int] {
        guard currentBPM > 0 else { return Array(repeating: 0, count: 8) }
        return [-9, -4, 1, -2, 4, 8, 3, 0].map { max(45, currentBPM + $0) }
    }

    var body: some View {
        GeometryReader { geo in
            let maxBPM = max(readings.max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<8, id: \.self) { index in
                    let bpm = readings[index]
                    let fraction = CGFloat(bpm) / CGFloat(maxBPM)
                    Capsule()
                        .fill(bpm >= 100 ? Color.navHRHigh : Color.navHRNormal.opacity(0.50))
                        .frame(width: max(3, (geo.size.width - 21) / 8), height: max(6, geo.size.height * fraction))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 30)
    }
}

private struct AQIArcGauge: View {
    let aqi: Int
    var categoryLabel: String = "—"

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height)
            let radius = min(size.width / 2, size.height) - 8
            let fillEnd = Angle.degrees(180 - (Double(min(max(aqi, 0), 200)) / 200.0 * 180.0))

            var trackPath = Path()
            trackPath.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            context.stroke(trackPath, with: .color(Color.white.opacity(0.10)), style: StrokeStyle(lineWidth: 8, lineCap: .round))

            var fillPath = Path()
            fillPath.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: fillEnd, clockwise: false)
            context.stroke(fillPath, with: .color(aqiColor(aqi)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        }
        .frame(height: 36)
        .overlay(alignment: .bottom) {
            Text(categoryLabel)
                .font(.navWidgetValue(size: 13, weight: .bold))
                .foregroundStyle(aqiColor(aqi))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

private struct WindCompassView: View {
    let degrees: Double
    let size: CGFloat

    var body: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let radius = min(canvasSize.width, canvasSize.height) / 2 - 2

            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Color.white.opacity(0.10)),
                lineWidth: 1
            )

            for tick in stride(from: 0.0, to: 360.0, by: 90.0) {
                let angle = Angle.degrees(tick - 90).radians
                var path = Path()
                path.move(to: CGPoint(x: center.x + cos(angle) * (radius - 3), y: center.y + sin(angle) * (radius - 3)))
                path.addLine(to: CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius))
                context.stroke(path, with: .color(Color.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }

            let angle = Angle.degrees(degrees - 90).radians
            var needle = Path()
            needle.move(to: center)
            needle.addLine(to: CGPoint(x: center.x + cos(angle) * (radius - 4), y: center.y + sin(angle) * (radius - 4)))
            context.stroke(needle, with: .color(Color.navWindValue), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)),
                with: .color(Color.navWindValue)
            )
        }
        .frame(width: size, height: size)
        .overlay(alignment: .top) {
            Text("N")
                .font(.navWidgetLabel(size: 6))
                .foregroundStyle(Color.white.opacity(0.30))
                .offset(y: -1)
        }
        .overlay(alignment: .trailing) {
            Text("E")
                .font(.navWidgetLabel(size: 6))
                .foregroundStyle(Color.white.opacity(0.30))
                .offset(x: -2)
        }
    }
}

private struct HumidityFillBar: View {
    let humidity: Int

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 8)

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.navHumidFill)
                    .frame(width: geo.size.width * CGFloat(min(max(humidity, 0), 100)) / 100.0, height: 8)

                Rectangle()
                    .fill(Color.navHumidValue.opacity(0.50))
                    .frame(width: 1.5, height: 14)
                    .offset(x: geo.size.width * 0.60 - 0.75, y: -3)

                Text("60")
                    .font(.navWidgetLabel(size: 9))
                    .foregroundStyle(Color.navHumidValue.opacity(0.50))
                    .offset(x: geo.size.width * 0.60 - 8, y: -16)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 18)
    }
}

private struct PollenDots: View {
    let levelIndex: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { index in
                Circle()
                    .fill(index < levelIndex ? Color.navPollenValue : Color.white.opacity(0.15))
                    .frame(width: 10, height: 10)
            }
        }
    }
}

private struct ElevationChevronRow: View {
    let grades: [Double]
    let scale: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(grades.enumerated()), id: \.offset) { _, grade in
                let spec = chevronSpec(for: grade)
                Text(">")
                    .font(.navWidgetValue(size: spec.fontSize * scale, weight: .black))
                    .foregroundStyle(spec.color.opacity(spec.opacity))
                    .rotationEffect(.degrees(grade < 0 ? 90 : -90))
            }
        }
        .frame(height: 32 * scale)
    }

    private func chevronSpec(for grade: Double) -> (fontSize: CGFloat, color: Color, opacity: Double) {
        let color = grade < 0 ? Color.navElevDescent : Color.navElevClimb
        switch abs(grade) {
        case 0..<1: return (13, Color.white, 0.20)
        case 1..<3: return (14, Color.white, 0.35)
        case 3..<5: return (16, color, 0.70)
        case 5..<8: return (20, color, 1.0)
        case 8..<12: return (24, Color.navElevSteep, 1.0)
        default: return (28, Color.navElevSteep, 1.0)
        }
    }
}

private struct CalorieRing: View {
    let calories: Int
    let goal: Int
    let size: CGFloat

    var body: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let radius = min(canvasSize.width, canvasSize.height) / 2 - 6
            let startDeg = 135.0
            let totalDeg = 270.0
            let fillDeg = startDeg + totalDeg * min(Double(calories) / Double(max(goal, 1)), 1.0)

            var track = Path()
            track.addArc(center: center, radius: radius, startAngle: .degrees(startDeg), endAngle: .degrees(startDeg + totalDeg), clockwise: false)
            context.stroke(track, with: .color(Color.white.opacity(0.10)), style: StrokeStyle(lineWidth: 6, lineCap: .round))

            var fill = Path()
            fill.addArc(center: center, radius: radius, startAngle: .degrees(startDeg), endAngle: .degrees(fillDeg), clockwise: false)
            context.stroke(fill, with: .color(Color.navCalValue), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

private struct MiniStat: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.navWidgetLabel(size: 10))
                .foregroundStyle(Color.white.opacity(0.40))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            Text(value)
                .font(.navWidgetValue(size: 18, weight: .bold))
                .foregroundStyle(color)
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func aqiColor(_ aqi: Int) -> Color {
    switch aqi {
    case ...50: return Color.navAQIGood
    case 51...100: return Color.navAQIModerate
    case 101...150: return Color.navAQISensitive
    default: return Color.navAQIUnhealthy
    }
}
