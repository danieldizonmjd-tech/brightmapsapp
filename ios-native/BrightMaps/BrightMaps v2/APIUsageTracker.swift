#if DEBUG
import Foundation
import Observation

enum TrackedAPI: String, CaseIterable {
    case googlePlacesAutocomplete = "Places Autocomplete"
    case googlePlacesDetails = "Places Details"
    case googlePlacesNearby = "Places Nearby"
    case googlePlacesTextSearch = "Places Text Search"
    case reverseGeocode = "Reverse Geocode (Apple)"
    case mkLocalSearch = "MKLocalSearch (Apple, free)"
    case routeCalculation = "Route Calculation"
    case aqiFetch = "AQI Fetch"
    case weatherFetch = "Weather Fetch"
    case pollenForecast = "Pollen Forecast"
    case pollenHeatmapTile = "Pollen Heatmap Tile"
    case infrastructureQuery = "Infrastructure Query"
    case multimodalRoute = "Multimodal Route"
    case cacheHit = "Cache Hit"

    var isFree: Bool {
        switch self {
        case .reverseGeocode, .mkLocalSearch, .cacheHit, .infrastructureQuery, .multimodalRoute:
            return true
        default:
            return false
        }
    }

    var estimatedCostPerCall: Double {
        switch self {
        case .googlePlacesAutocomplete:
            return 0.00283
        case .googlePlacesDetails:
            return 0.034
        case .googlePlacesNearby, .googlePlacesTextSearch:
            return 0.032
        case .weatherFetch:
            return 0.0002
        case .pollenForecast, .pollenHeatmapTile:
            return 0.010
        default:
            return 0.0
        }
    }
}

@Observable
final class APIUsageTracker {
    static let shared = APIUsageTracker()

    private(set) var callCounts: [TrackedAPI: Int] = [:]
    private(set) var sessionStartTime: Date = .now

    private init() {}

    func track(_ api: TrackedAPI) {
        callCounts[api, default: 0] += 1
    }

    var estimatedSessionCost: Double {
        callCounts.reduce(0.0) { sum, pair in
            sum + Double(pair.value) * pair.key.estimatedCostPerCall
        }
    }

    func reset() {
        callCounts = [:]
        sessionStartTime = .now
    }
}
#endif
