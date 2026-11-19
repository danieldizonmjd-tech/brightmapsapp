import SwiftUI

struct TransitPulseWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.transitPulse

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Transit")
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text(navState.nextTransitArrivalMin > 0 ? "\(navState.nextTransitArrivalMin)" : "--")
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .foregroundStyle(makeItColor)
                        .contentTransition(.numericText())
                    Text("min")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                }
                Text(navState.nextTransitRoute.isEmpty ? "nearest stop" : navState.nextTransitRoute)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 4) {
                Text(navState.nearestStopName.isEmpty ? "stop nearby" : navState.nearestStopName)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.65)
                Text("\(Int(navState.nearestStopDistanceFt.rounded())) ft")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.52))
                Image(systemName: navState.canMakeTransit ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(makeItColor)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Transit Pulse")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(navState.nextTransitArrivalMin > 0 ? "\(navState.nextTransitArrivalMin)" : "--")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(makeItColor)
                    .contentTransition(.numericText())
                Text("min")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
            }

            Text(navState.nextTransitRoute.isEmpty ? "next arrival" : navState.nextTransitRoute)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.68))

            TransitMakeItBar(walkMinutes: navState.walkTimeToStopMin, arrivalMinutes: navState.nextTransitArrivalMin)
                .padding(.top, 3)

            Spacer(minLength: 4)

            Text(navState.nearestStopName.isEmpty ? "nearest stop" : navState.nearestStopName)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.52))
                .minimumScaleFactor(0.65)

            Text("after next: \(afterNextText)")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var makeItColor: Color {
        navState.canMakeTransit ? Color(hex: "#5DCAA5") : Color(hex: "#EF9080")
    }

    private var afterNextText: String {
        navState.transitAfterNextMin > 0 ? "\(navState.transitAfterNextMin) min" : "live"
    }
}
