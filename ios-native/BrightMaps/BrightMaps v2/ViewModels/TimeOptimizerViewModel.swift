import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class TimeOptimizerViewModel {
    private(set) var response: TimeOptimizerResponse?
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    func load(route: Route, travelMode: TravelMode, authToken: String? = nil) async {
        guard FeatureGate.isEnabled(.timeOptimizer),
              let origin = route.polylineCoords.first,
              let destination = route.polylineCoords.last else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            response = try await BrightMapsAPI.fetchTimeOptimizer(
                origin: origin,
                destination: destination,
                travelMode: travelMode,
                authToken: authToken
            )
        } catch {
            errorMessage = "Best-time planning is unavailable right now."
        }
    }
}
