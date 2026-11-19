import WidgetKit
import SwiftUI

@main
struct BrightMapsWidgetBundle: WidgetBundle {
    var body: some Widget {
        BrightMapsWidget()
        ShadeForecastWidget()
        HealthComfortDashboardWidget()
        BestWalkWindowWidget()
        LiveNavigationWidget()
        StandByComfortWidget()
        BrightMapsWidgetLiveActivity()
    }
}
