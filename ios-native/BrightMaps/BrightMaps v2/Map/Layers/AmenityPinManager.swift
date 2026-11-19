import CoreLocation
import Foundation
import GoogleMaps

struct AmenityPoint: Codable, Identifiable, Equatable {
    let id: UUID
    let type: AmenityType
    let coordinate: CLLocationCoordinate2D
    let name: String
    let distanceFromRouteFt: Double

    nonisolated init(
        id: UUID = UUID(),
        type: AmenityType,
        coordinate: CLLocationCoordinate2D,
        name: String,
        distanceFromRouteFt: Double
    ) {
        self.id = id
        self.type = type
        self.coordinate = coordinate
        self.name = name
        self.distanceFromRouteFt = distanceFromRouteFt
    }

    enum CodingKeys: String, CodingKey {
        case id, type, coordinate, name
        case distanceFromRouteFt = "distance_from_route_ft"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decode(AmenityType.self, forKey: .type)
        coordinate = try MapCoordinateCoding.decodeCoordinate(from: c, forKey: .coordinate)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? type.rawValue
        distanceFromRouteFt = try c.decodeIfPresent(Double.self, forKey: .distanceFromRouteFt) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try MapCoordinateCoding.encode(coordinate: coordinate, into: &c, forKey: .coordinate)
        try c.encode(name, forKey: .name)
        try c.encode(distanceFromRouteFt, forKey: .distanceFromRouteFt)
    }
}

final class AmenityPinManager {
    private var markers: [GMSMarker] = []
    private weak var mapView: GMSMapView?
    private let maxOffRouteDistanceFt: Double = 80

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    func placeAmenities(_ amenities: [AmenityPoint]) {
        clearMarkers()

        for amenity in amenities where amenity.distanceFromRouteFt <= maxOffRouteDistanceFt {
            let marker = GMSMarker(position: amenity.coordinate)
            marker.iconView = AmenityPinView(type: amenity.type)
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.zIndex = 18
            marker.title = amenity.name
            marker.snippet = String(format: "%.0f ft from route", amenity.distanceFromRouteFt)
            marker.userData = amenity
            marker.map = mapView
            markers.append(marker)
        }
    }

    func clearMarkers() {
        markers.forEach { $0.map = nil }
        markers.removeAll()
    }
}
