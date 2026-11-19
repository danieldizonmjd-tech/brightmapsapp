import CoreLocation
import Foundation
import Observation

struct PlaceDetail: Identifiable, Hashable {
    var placeID: String
    var name: String
    var address: String
    var category: String
    var latitude: Double
    var longitude: Double
    var phone: String?
    var website: String?
    var rating: Double
    var reviewCount: Int?
    var weekdayHours: [String]?

    var id: String { placeID }

    init(place: Place) {
        self.placeID = place.placeId ?? place.id.uuidString
        self.name = place.name
        self.address = place.address
        self.category = place.category
        self.latitude = place.coordinate.latitude
        self.longitude = place.coordinate.longitude
        self.phone = place.phone
        self.website = place.website
        self.rating = place.rating
        self.reviewCount = place.reviewCount
        self.weekdayHours = place.weekdayHours
    }
}

actor PlaceDetailCache {

    static let shared = PlaceDetailCache()
    private var cache: [String: PlaceDetail] = [:]

    func get(_ placeID: String) -> PlaceDetail? {
        cache[placeID]
    }

    func set(_ placeID: String, detail: PlaceDetail) {
        cache[placeID] = detail
    }

    func clearSession() {
        cache.removeAll()
    }
}

@Observable
final class PlaceDetailViewModel {

    private(set) var detail: PlaceDetail?
    private(set) var isLoading = false

    func load(placeID: String) async {
        if let cached = await PlaceDetailCache.shared.get(placeID) {
            #if DEBUG
            APIUsageTracker.shared.track(.cacheHit)
            #endif
            detail = cached
            return
        }

        isLoading = true
        defer { isLoading = false }

        if let fetched = await GooglePlacesClient.shared.fetchDetails(
            placeID: placeID,
            context: "place_detail_screen"
        ) {
            await PlaceDetailCache.shared.set(placeID, detail: fetched)
            detail = fetched
        }
    }
}
