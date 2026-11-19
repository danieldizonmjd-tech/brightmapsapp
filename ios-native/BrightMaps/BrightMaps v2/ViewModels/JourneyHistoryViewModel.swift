import Foundation
import Observation

@Observable
@MainActor
final class JourneyHistoryViewModel {
    var selectedPeriod: String = "month"
    private(set) var summary: JourneySummaryResponse?
    private(set) var journeys: [JourneyPreview] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    func load(authToken: String? = nil) async {
        guard FeatureGate.isEnabled(.journeyHistory) else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let summaryResponse = BrightMapsAPI.fetchJourneySummary(period: selectedPeriod, authToken: authToken)
            async let listResponse = BrightMapsAPI.fetchJourneyList(authToken: authToken)
            summary = try await summaryResponse
            journeys = try await listResponse.journeys
        } catch {
            errorMessage = "Journey history is unavailable right now."
        }
    }
}
