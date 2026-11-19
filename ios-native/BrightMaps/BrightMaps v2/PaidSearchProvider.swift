import CoreLocation
import Observation

struct GooglePlaceSuggestion: Identifiable, Hashable {
    var placeID: String
    var primaryText: String
    var secondaryText: String
    var category: String

    var id: String { placeID }
}

actor GooglePlacesClient {
    static let shared = GooglePlacesClient()

    func autocomplete(
        query: String,
        location: CLLocationCoordinate2D,
        sessionToken: String
    ) async -> [GooglePlaceSuggestion] {
        let places = (try? await BrightMapsAPI.autocomplete(
            query: query,
            near: location,
            sessionToken: sessionToken
        )) ?? []
        return places.compactMap { place in
            guard let placeID = place.placeId, !placeID.isEmpty else { return nil }
            return GooglePlaceSuggestion(
                placeID: placeID,
                primaryText: place.name,
                secondaryText: place.address,
                category: place.category
            )
        }
    }

    func fetchDetails(placeID: String, context: String) async -> PlaceDetail? {
        guard let place = try? await BrightMapsAPI.fetchPlaceDetail(
            placeId: placeID,
            enriched: context == "place_detail_screen",
            context: context
        ) else {
            return nil
        }
        return await MainActor.run {
            PlaceDetail(place: place)
        }
    }
}

@Observable
final class PaidSearchProvider {

    private(set) var suggestions: [GooglePlaceSuggestion] = []
    private var searchTask: Task<Void, Never>?
    private var sessionToken: String = UUID().uuidString

    func search(query: String, near coordinate: CLLocationCoordinate2D) {
        guard query.count >= 2 else {
            suggestions = []
            return
        }

        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }

            let results = await GooglePlacesClient.shared.autocomplete(
                query: query,
                location: coordinate,
                sessionToken: sessionToken
            )

            await MainActor.run {
                self.suggestions = results
            }
        }
    }

    func searchNow(query: String, near coordinate: CLLocationCoordinate2D) async -> [GooglePlaceSuggestion] {
        guard query.count >= 2 else { return [] }
        return await GooglePlacesClient.shared.autocomplete(
            query: query,
            location: coordinate,
            sessionToken: sessionToken
        )
    }

    func endSession() {
        sessionToken = UUID().uuidString
        searchTask?.cancel()
        suggestions = []
    }
}
