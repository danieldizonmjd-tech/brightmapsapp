import SwiftUI

struct ComfortScoreWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.comfortScore

    var body: some View {
        switch layoutMode {
        case .portrait: portraitBody
        case .landscape: landscapeBody
        }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Comfort")
                Text("\(navState.comfortScore)")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(navWidgetComfortColor(navState.comfortScore))
                    .contentTransition(.numericText())
                Text(verdict)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 5) {
                ForEach(topFactors, id: \.name) { factor in
                    HStack(spacing: 5) {
                        Text(factor.name)
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                        Circle()
                            .fill(navWidgetComfortColor(factor.score))
                            .frame(width: 7, height: 7)
                    }
                }
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Comfort Score")

            HStack(alignment: .center, spacing: 12) {
                ComfortScoreArc(score: navState.comfortScore)
                    .frame(width: 62, height: 62)
                    .overlay(
                        Text("\(navState.comfortScore)")
                            .font(.system(size: 18, weight: .black, design: .rounded))
                            .foregroundStyle(navWidgetComfortColor(navState.comfortScore))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(verdict)
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(dominantText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }

            Spacer(minLength: 4)

            ForEach(factorBreakdown, id: \.name) { factor in
                HStack(spacing: 6) {
                    Text(factor.name)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 34, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(.white.opacity(0.1))
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(navWidgetComfortColor(factor.score))
                                .frame(width: geo.size.width * CGFloat(max(0, min(factor.score, 100))) / 100)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var verdict: String {
        navState.comfortBreakdown.verdict.isEmpty ? "live" : navState.comfortBreakdown.verdict
    }

    private var dominantText: String {
        navState.comfortBreakdown.dominantFactor.isEmpty ? "balanced factors" : "mainly \(navState.comfortBreakdown.dominantFactor)"
    }

    private var factorBreakdown: [(name: String, score: Int)] {
        [
            ("shade", navState.comfortBreakdown.shadeScore),
            ("heat", navState.comfortBreakdown.heatScore),
            ("uv", navState.comfortBreakdown.uvScore),
            ("air", navState.comfortBreakdown.aqiScore),
            ("wind", navState.comfortBreakdown.windScore)
        ]
    }

    private var topFactors: [(name: String, score: Int)] {
        Array(factorBreakdown.sorted { $0.score < $1.score }.prefix(3))
    }
}

#Preview("Comfort Portrait") {
    return ComfortScoreWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#183F38"))
}

#Preview("Comfort Landscape") {
    return ComfortScoreWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 150, height: 150)
        .background(Color(hex: "#183F38"))
}
