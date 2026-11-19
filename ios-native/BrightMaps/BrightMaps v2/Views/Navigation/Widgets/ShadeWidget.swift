import SwiftUI

struct ShadeWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    let widgetType = NavWidgetType.shade

    var body: some View {
        if navState.shadeFeaturesAvailable {
            switch layoutMode {
            case .portrait: portraitBody
            case .landscape: landscapeBody
            }
        } else {
            unavailableBody
        }
    }

    private var unavailableBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetSmallLabel(text: "Shade")
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: layoutMode == .landscape ? 24 : 18, weight: .bold))
                .foregroundStyle(Color(hex: "#F0C060"))
            Text("Unavailable")
                .font(.system(size: layoutMode == .landscape ? 17 : 14, weight: .black, design: .rounded))
                .foregroundStyle(.white)
            Text("outside shade region")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
                .minimumScaleFactor(0.72)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Shade")
                Text("\(Int(navState.shadePercentRemaining.rounded()))%")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text(navState.shadeQualityLabel)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(shadeAccentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 6) {
                ShadeSegmentSparkline(segments: navState.shadeSegments, maxBars: 6)
                    .frame(height: 18)
                HStack(spacing: 3) {
                    Image(systemName: navState.shadePrimarySource.sfSymbol)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                    Text(navState.shadePrimarySource.displayLabel)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                }
                if navState.shadeDataConfidence < 0.55 {
                    Text("est.")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: "#F0C060").opacity(0.85))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(hex: "#F0C060").opacity(0.12))
                        .clipShape(Capsule())
                }
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Shade Coverage")

            Text("\(Int(navState.shadePercentRemaining.rounded()))%")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.70)

            ShadeSegmentSparkline(segments: navState.shadeSegments, maxBars: 8)
                .frame(height: 24)

            Spacer(minLength: 4)

            HStack {
                Text(navState.shadeQualityLabel)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(shadeAccentColor)
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: navState.shadePrimarySource.sfSymbol)
                        .font(.system(size: 9, weight: .medium))
                    Text(navState.shadePrimarySource.displayLabel)
                }
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
            }

            HStack(spacing: 10) {
                if navState.shadePrimarySource.normalized == .mixed ||
                    navState.shadePrimarySource.normalized == .building {
                    HStack(spacing: 3) {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 9))
                        Text("\(Int(navState.shadeAheadBuildingPct.rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.55))
                }
                if navState.shadePrimarySource.normalized == .mixed ||
                    navState.shadePrimarySource.normalized == .canopy {
                    HStack(spacing: 3) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 9))
                        Text("\(Int(navState.shadeAheadCanopyPct.rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                if navState.shadeDataConfidence < 0.55 {
                    Label("estimated", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: "#F0C060").opacity(0.78))
                }
            }

            Text(transitionText)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .minimumScaleFactor(0.72)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var shadeAccentColor: Color {
        shadeColor(for: navState.shadePercentRemaining)
    }

    private var transitionText: String {
        let feet = max(0, Int(navState.nextShadeTransitionFt.rounded()))
        if feet <= 0 { return navState.shadePercentRemaining >= 50 ? "shade holds" : "open stretch" }
        return navState.shadePercentRemaining >= 50 ? "sun in \(feet) ft" : "shade in \(feet) ft"
    }
}

#Preview("Shade Portrait") {
    return ShadeWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#2E4A35"))
}

#Preview("Shade Landscape") {
    return ShadeWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 140, height: 140)
        .background(Color(hex: "#2E4A35"))
}
