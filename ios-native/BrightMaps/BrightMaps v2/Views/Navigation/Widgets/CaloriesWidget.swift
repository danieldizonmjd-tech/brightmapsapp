import SwiftUI

struct CaloriesWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.calories

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Calories")
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(navState.caloriesBurned)")
                        .font(.system(size: 29, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("kcal")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.60))
                }
                Text("\(navState.activeMinutes) active min")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 4) {
                Text(String(format: "%.1f kcal/min", navState.calorieBurnRatePerMin))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(hex: "#EF9080"))
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.70)
                Text(heartRateText)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                goalBar
                    .frame(width: 58, height: 4)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Calories")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(navState.caloriesBurned)")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.65)
                Text("kcal")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.bottom, 2)
            }

            Text("Est. total: \(navState.projectedTotalCalories) kcal")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.65))
                .contentTransition(.numericText())
                .minimumScaleFactor(0.75)

            Spacer(minLength: 4)

            goalBar
                .frame(height: 5)

            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(hex: "#EF9080"))
                Text(String(format: "%.1f/min", navState.calorieBurnRatePerMin))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .contentTransition(.numericText())
                Spacer()
                Text(heartRateText)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.50))
            }

            Text(cadenceText)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var heartRateText: String {
        guard navState.heartRateBPM > 0 else { return "HR unavailable" }
        guard navState.heartRateZone > 0 else { return "\(navState.heartRateBPM) BPM" }
        return "\(navState.heartRateBPM) BPM - Z\(navState.heartRateZone) \(navState.heartRateZoneLabel)"
    }

    private var cadenceText: String {
        navState.cadenceStepsPerMin > 0 ? "\(navState.cadenceStepsPerMin) steps/min" : "cadence pending"
    }

    private var goalBar: some View {
        GeometryReader { geo in
            let goal = max(navState.dailyCalorieGoal, 1)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(.white.opacity(0.12))
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(hex: "#EF9080"))
                    .frame(width: navState.dailyCalorieGoal > 0 ? geo.size.width * CGFloat(min(1, Double(navState.caloriesBurned) / Double(goal))) : geo.size.width * 0.18)
            }
        }
    }
}

#Preview("Calories Portrait") {
    return CaloriesWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#3A1A1A"))
}

#Preview("Calories Landscape") {
    return CaloriesWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 140, height: 140)
        .background(Color(hex: "#3A1A1A"))
}
