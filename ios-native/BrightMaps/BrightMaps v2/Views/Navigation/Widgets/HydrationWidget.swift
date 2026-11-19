import SwiftUI

struct HydrationWidget: NavWidget {
    @ObservedObject var navState: LiveNavState
    let layoutMode: WidgetLayoutMode
    @Environment(\.logHydrationDrink) private var logHydrationDrink
    @State private var pulseScale: Double = 1.0
    @State private var showLogged = false
    let widgetType = NavWidgetType.hydration

    var body: some View {
        Group {
            switch layoutMode {
            case .portrait: portraitBody
            case .landscape: landscapeBody
            }
        }
        .overlay(alignment: .topTrailing) {
            if showLogged {
                Text("logged")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(hex: "#5DCAA5"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.28), in: Capsule())
                    .padding(8)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            logHydrationDrink()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) { showLogged = true }
            Task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.2)) { showLogged = false }
                }
            }
        }
        .onAppear { startPulse() }
        .onChange(of: navState.hydrationDrinkNow) { _, _ in startPulse() }
    }

    private var portraitBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                WidgetSmallLabel(text: "Hydration")
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(navState.hydrationRecommendedSipOz)")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(navState.hydrationDrinkNow ? Color(hex: "#F0C060") : .white)
                        .contentTransition(.numericText())
                        .scaleEffect(navState.hydrationDrinkNow ? pulseScale : 1.0)
                    Text("oz")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text(navState.hydrationDrinkNow ? "drink now" : "\(navState.hydrationMinutesSinceDrink) min ago")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(navState.hydrationDrinkNow ? Color(hex: "#F0C060") : .white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)

            WidgetVerticalDivider()

            VStack(alignment: .trailing, spacing: 4) {
                Text("intake")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.4))
                Text(String(format: "%.0f oz", navState.hydrationTotalIntakeOz))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text("~\(Int(navState.hydrationSweatLossOz.rounded())) oz lost")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetSmallLabel(text: "Hydration")

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(navState.hydrationRecommendedSipOz)")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(navState.hydrationDrinkNow ? Color(hex: "#F0C060") : .white)
                    .contentTransition(.numericText())
                    .scaleEffect(navState.hydrationDrinkNow ? pulseScale : 1.0)
                Text("oz")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.bottom, 2)
            }

            Text(navState.hydrationDrinkNow ? "drink now" : "last drink \(navState.hydrationMinutesSinceDrink) min ago")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(navState.hydrationDrinkNow ? Color(hex: "#F0C060") : .white.opacity(0.62))

            Spacer(minLength: 4)

            HydrationBalanceBars(intake: navState.hydrationTotalIntakeOz, sweatLoss: navState.hydrationSweatLossOz)

            Text(String(format: "%.1f oz since last drink", navState.hydrationOzSinceLastDrink))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.50))
                .contentTransition(.numericText())
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func startPulse() {
        pulseScale = 1.0
        guard navState.hydrationDrinkNow else { return }
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
            pulseScale = 1.06
        }
    }
}

#Preview("Hydration Portrait") {
    return HydrationWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 180, height: 84)
        .background(Color(hex: "#183A48"))
}

#Preview("Hydration Landscape") {
    return HydrationWidget(navState: .preview, layoutMode: .portrait)
        .frame(width: 150, height: 150)
        .background(Color(hex: "#183A48"))
}
