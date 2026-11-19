import Foundation
import CoreLocation

// MARK: - PlaceReview
struct PlaceReview: Codable, Hashable {
    var authorName: String
    var rating: Double
    var text: String
    var relativeTime: String
}

// MARK: - Place
struct Place: Identifiable, Codable, Hashable {
    var id: UUID
    var placeId: String?
    var name: String
    var address: String
    var coordinate: CLLocationCoordinate2D
    var category: String
    var rating: Double
    var distance: Double   // miles from user
    var isOpen: Bool?
    var hours: String
    var description: String

    // Rich detail fields (populated via Google Places Details API)
    var phone: String? = nil
    var website: String? = nil
    var photoReferences: [String]? = nil
    var reviewCount: Int? = nil
    var priceLevel: Int? = nil
    var reviews: [PlaceReview]? = nil
    var weekdayHours: [String]? = nil

    var formattedRating: String {
        rating > 0 ? String(format: "%.1f ★", rating) : ""
    }

    var priceLevelString: String {
        guard let level = priceLevel, level > 0 else { return "" }
        return String(repeating: "$", count: min(level, 4))
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (l: Place, r: Place) -> Bool { l.id == r.id }
}

// MARK: - Hardcoded Atlanta Places
extension Place {
    static let hardcodedPlaces: [Place] = [
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000001")!,
            placeId: nil,
            name: "Piedmont Park",
            address: "400 Park Dr NE, Atlanta, GA 30306",
            coordinate: CLLocationCoordinate2D(latitude: 33.7870, longitude: -84.3733),
            category: "park",
            rating: 4.8,
            distance: 1.2,
            isOpen: true,
            hours: "Open daily · 6 AM – 11 PM",
            description: "Atlanta's beloved 185-acre urban green space, home to festivals, trails, and stunning city views."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000002")!,
            placeId: nil,
            name: "Krog Street Market",
            address: "99 Krog St NE, Atlanta, GA 30307",
            coordinate: CLLocationCoordinate2D(latitude: 33.7528, longitude: -84.3607),
            category: "food",
            rating: 4.6,
            distance: 0.8,
            isOpen: true,
            hours: "Open · Closes 10 PM",
            description: "An eclectic indoor-outdoor market with local vendors, restaurants, and artisan shops in Inman Park."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000003")!,
            placeId: nil,
            name: "BeltLine Eastside Trail",
            address: "Eastside Trail, Atlanta, GA 30307",
            coordinate: CLLocationCoordinate2D(latitude: 33.7601, longitude: -84.3644),
            category: "park",
            rating: 4.9,
            distance: 0.5,
            isOpen: true,
            hours: "Open daily · 6 AM – 11 PM",
            description: "A 2.25-mile paved multi-use trail connecting neighborhoods from Piedmont Park to Reynoldstown."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000004")!,
            placeId: nil,
            name: "MARTA King Memorial",
            address: "503 Decatur St SE, Atlanta, GA 30312",
            coordinate: CLLocationCoordinate2D(latitude: 33.7494, longitude: -84.3769),
            category: "transit",
            rating: 3.9,
            distance: 0.3,
            isOpen: true,
            hours: "Mon–Fri 5 AM – 1 AM · Sat–Sun 6 AM – 1 AM",
            description: "MARTA rail station on the Blue/Green lines, serving Downtown Atlanta and the MLK historic district."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000005")!,
            placeId: nil,
            name: "Freedom Park",
            address: "Freedom Pkwy NE, Atlanta, GA 30307",
            coordinate: CLLocationCoordinate2D(latitude: 33.7686, longitude: -84.3598),
            category: "park",
            rating: 4.7,
            distance: 1.6,
            isOpen: true,
            hours: "Open daily · Dawn to Dusk",
            description: "A linear park connecting Inman Park and Poncey-Highland, featuring a 1.8-mile greenway trail."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000006")!,
            placeId: nil,
            name: "Ponce City Market",
            address: "675 Ponce De Leon Ave NE, Atlanta, GA 30308",
            coordinate: CLLocationCoordinate2D(latitude: 33.7718, longitude: -84.3667),
            category: "shopping",
            rating: 4.7,
            distance: 1.9,
            isOpen: true,
            hours: "Open · Closes 9 PM",
            description: "A historic Sears building transformed into a vibrant mixed-use market with shops, restaurants, and rooftop fun."
        ),
        Place(
            id: UUID(uuidString: "00000001-0000-0000-0000-000000000007")!,
            placeId: nil,
            name: "Fetch Dog Park",
            address: "787 Dekalb Ave NE, Atlanta, GA 30307",
            coordinate: CLLocationCoordinate2D(latitude: 33.7564, longitude: -84.3558),
            category: "park",
            rating: 4.5,
            distance: 1.1,
            isOpen: true,
            hours: "Open daily · 7 AM – 9 PM",
            description: "A beloved off-leash dog park along the BeltLine with separate areas for large and small dogs."
        )
    ]
}
