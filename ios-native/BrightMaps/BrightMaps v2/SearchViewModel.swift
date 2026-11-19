import MapKit
import Observation

@Observable
@MainActor
final class SearchViewModel {

    enum SearchResult: Identifiable {
        case apple(MKMapItem)
        case google(GooglePlaceSuggestion)

        var id: String {
            switch self {
            case .apple(let item):
                let coordinate = item.placemark.coordinate
                return item.placemark.title ?? "\(coordinate.latitude),\(coordinate.longitude)"
            case .google(let suggestion):
                return suggestion.placeID
            }
        }

        var displayName: String {
            switch self {
            case .apple(let item): return item.name ?? ""
            case .google(let suggestion): return suggestion.primaryText
            }
        }

        var displayAddress: String {
            switch self {
            case .apple(let item): return item.placemark.title ?? ""
            case .google(let suggestion): return suggestion.secondaryText
            }
        }
    }

    private(set) var results: [SearchResult] = []
    private(set) var isSearching = false

    private let freeProvider = FreeSearchProvider()
    private let paidProvider = PaidSearchProvider()
    private var searchTask: Task<Void, Never>?
    private var resultCache: [String: [SearchResult]] = [:]

    var searchText: String = "" {
        didSet { performSearch() }
    }

    private var region: MapKit.MKCoordinateRegion = .init()

    func setRegion(_ region: MapKit.MKCoordinateRegion) {
        self.region = region
    }

    private func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()

        guard query.count >= 2 else {
            results = []
            isSearching = false
            return
        }

        let cacheKey = searchCacheKey(query: query)
        if let cached = resultCache[cacheKey] {
            results = cached
            isSearching = false
            return
        }

        searchTask = Task {
            // Autocomplete: typing + debounce + min 2 chars + not cached.
            // Full text search: submit / category tap / "search this area" only.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }

            isSearching = true
            defer { isSearching = false }

            if FeatureGate.isEnabled(.googlePlacesAutocomplete) {
                let suggestions = await paidProvider.searchNow(query: query, near: region.center)
                guard !Task.isCancelled else { return }
                let mapped = suggestions.map { SearchResult.google($0) }
                resultCache[cacheKey] = mapped
                results = mapped
            } else {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = query
                request.region = region
                request.resultTypes = [.address, .pointOfInterest]

                let mapItems: [MKMapItem]
                do {
                    mapItems = try await MKLocalSearch(request: request).start().mapItems
                } catch {
                    mapItems = []
                }
                guard !Task.isCancelled else { return }
                let mapped = mapItems.map { SearchResult.apple($0) }
                resultCache[cacheKey] = mapped
                results = mapped
            }
        }
    }

    func onResultSelected(_ result: SearchResult) {
        if FeatureGate.isEnabled(.googlePlacesAutocomplete) {
            paidProvider.endSession()
        }
        _ = result
    }

    private func searchCacheKey(query: String) -> String {
        let lat = (region.center.latitude * 100).rounded() / 100
        let lng = (region.center.longitude * 100).rounded() / 100
        let tier = FeatureGate.isEnabled(.googlePlacesAutocomplete) ? "pro" : "free"
        return "\(tier)|\(query.lowercased())|\(lat),\(lng)"
    }
}
