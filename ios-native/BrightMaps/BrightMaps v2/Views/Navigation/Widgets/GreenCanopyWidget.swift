import SwiftUI

struct GreenCanopyWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.greenCanopy

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Canopy")
                Text("\(Int(navState.canopyPercent.rounded()))%")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: "#639922"))
                    .contentTransition(.numericText())
                Text(navState.canopyQualityLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                Text("Ahead")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                CanopySegmentSparkline(segments: navState.canopySegmentsAhead, maxBars: 6)
                    .frame(height: 14)
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Green Canopy")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(Int(navState.canopyPercent.rounded()))")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: "#639922"))
                    .contentTransition(.numericText())
                Text("%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
            }

            Text(navState.canopyQualityLabel)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.64))

            CanopySegmentSparkline(segments: navState.canopySegmentsAhead, maxBars: 8)
                .frame(height: 22)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Image(systemName: "leaf.fill")
                    .foregroundStyle(Color(hex: "#A8D5B0"))
                Text("Canopy coverage ahead")
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.58))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

