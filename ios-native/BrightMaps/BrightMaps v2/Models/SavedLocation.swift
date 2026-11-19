import Foundation
import CoreLocation

struct SavedLocation: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var subtitle: String
    var fullAddress: String
    var latitude: Double
    var longitude: Double
    var sfSymbol: String
    var colorHex: String

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
