#if DEBUG
import SwiftUI

private struct WidgetPreviewGallery: View {
    let mode: WidgetLayoutMode
    @ObservedObject var navState: LiveNavState

    private var columns: [GridItem] {
        [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(NavWidgetType.allCases) { type in
                    WidgetContainer(widgetType: type, isEditMode: false, layoutMode: mode, onRemove: {}) {
                        widget(for: type)
                    }
                    .aspectRatio(mode == .portrait ? 2.15 : 1.0, contentMode: .fit)
                }
            }
            .padding(16)
        }
        .background(Color(hex: "#0f1a12"))
        .environment(\.logHydrationDrink, {})
    }

    @ViewBuilder
    private func widget(for type: NavWidgetType) -> some View {
        switch type {
        case .elevationGrade: ElevationGradeWidget(navState: navState, layoutMode: mode)
        case .shade: ShadeWidget(navState: navState, layoutMode: mode)
        case .speedDirection: SpeedDirectionWidget(navState: navState, layoutMode: mode)
        case .weather: NavigationWeatherWidget(navState: navState, layoutMode: mode)
        case .calories: CaloriesWidget(navState: navState, layoutMode: mode)
        case .comfortScore: ComfortScoreWidget(navState: navState, layoutMode: mode)
        case .hydration: HydrationWidget(navState: navState, layoutMode: mode)
        case .greenCanopy: GreenCanopyWidget(navState: navState, layoutMode: mode)
        case .airQuality: AirQualityWidget(navState: navState, layoutMode: mode)
        case .transitPulse: TransitPulseWidget(navState: navState, layoutMode: mode)
        case .sunAngle: SunAngleWidget(navState: navState, layoutMode: mode)
        case .safetyScore: SafetyScoreWidget(navState: navState, layoutMode: mode)
        case .bikeSpeed, .rideDistance:
            NavWidgetSpecCard(widgetType: type, navState: navState, layoutPreference: .twoHalf)
        }
    }
}

#Preview("Nav Widgets Portrait") {
    let state = LiveNavState.preview

    return WidgetPreviewGallery(mode: .portrait, navState: state)
}

#Preview("Nav Widgets Landscape") {
    let state = LiveNavState.preview

    return WidgetPreviewGallery(mode: .landscape, navState: state)
}
#endif
