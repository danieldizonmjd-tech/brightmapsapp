import SwiftUI

struct ElevationGradeWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.elevationGrade

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Elevation")
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(Int(navState.currentElevationFeet.rounded()))")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("ft")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.60))
                }
                Text(String(format: "%.1f%% grade", abs(navState.currentGradePercent)))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(gradeColor)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                Text(netChangeText)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(netChangeColor)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.70)
                Text(navState.gradeSeverityLabel)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
                ElevationProfileSparkline(profile: navState.elevationProfileAhead, maxBars: 6)
                    .frame(height: 18)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Elevation")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(Int(navState.currentElevationFeet.rounded()))")
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.60)
                Text("ft")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.bottom, 2)
            }

            HStack(spacing: 6) {
                Image(systemName: gradeArrow)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(gradeColor)
                Text(String(format: "%.1f%% %@", abs(navState.currentGradePercent), navState.gradeSeverityLabel))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.70)
            }

            ElevationProfileSparkline(profile: navState.elevationProfileAhead, maxBars: 8)
                .frame(height: 24)

            Spacer(minLength: 4)

            Text(netChangeText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(netChangeColor)
                .contentTransition(.numericText())
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var gradeArrow: String {
        if navState.currentGradePercent > 0.5 { return "arrow.up.right" }
        if navState.currentGradePercent < -0.5 { return "arrow.down.right" }
        return "arrow.right"
    }

    private var gradeColor: Color {
        let grade = navState.currentGradePercent
        if grade > 6 { return Color(hex: "#EF9080") }
        if grade > 2 { return Color(hex: "#F0C060") }
        if grade < -2 { return Color(hex: "#7CE0D8") }
        return Color(hex: "#7CC2EF")
    }

    private var netChangeText: String {
        let value = Int(abs(navState.netElevationChangeFt).rounded())
        if value == 0 { return "level ahead" }
        return navState.netElevationChangeFt >= 0 ? "+\(value) ft net gain" : "-\(value) ft net loss"
    }

    private var netChangeColor: Color {
        navState.netElevationChangeFt >= 0 ? Color(hex: "#F0C060") : Color(hex: "#7CE0D8")
    }
}

#Preview("Elevation Portrait") {
    return ElevationGradeWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#1E4A45"))
}

#Preview("Elevation Landscape") {
    return ElevationGradeWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 140, height: 140)
        .background(Color(hex: "#1E4A45"))
}
