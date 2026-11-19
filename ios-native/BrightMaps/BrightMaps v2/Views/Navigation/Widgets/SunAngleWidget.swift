import SwiftUI

struct SunAngleWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.sunAngle

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Sun Angle")
                Text("\(Int(navState.solarElevationDegrees.rounded()))°")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: "#F0C060"))
                    .contentTransition(.numericText())
                Text(navState.shadowLengthLabel.isEmpty ? "shadow live" : "\(navState.shadowLengthLabel) shadow")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                Text(navState.sunRelativeToHeading.advice)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.70)
                Text(navState.sunsetTimeLabel.isEmpty ? "sunset live" : "sunset \(navState.sunsetTimeLabel)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.52))
                SunPositionDiagram(solarAzimuth: navState.solarAzimuthDegrees, userHeading: navState.headingDegrees)
                    .frame(width: 28, height: 28)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Sun Angle")

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(navState.solarElevationDegrees.rounded()))°")
                        .font(.system(size: 36, weight: .black, design: .rounded))
                        .foregroundStyle(Color(hex: "#F0C060"))
                        .contentTransition(.numericText())
                    Text("\(Int(navState.solarAzimuthDegrees.rounded()))° az")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.52))
                }
                SunPositionDiagram(solarAzimuth: navState.solarAzimuthDegrees, userHeading: navState.headingDegrees)
                    .frame(width: 48, height: 48)
            }

            Spacer(minLength: 4)

            Text(navState.sunRelativeToHeading.advice)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.76))

            HStack {
                Text(navState.shadowLengthLabel.isEmpty ? "shadow live" : "\(navState.shadowLengthLabel) shadow")
                Spacer()
                Text(navState.sunsetTimeLabel.isEmpty ? "sunset live" : navState.sunsetTimeLabel)
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.48))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

