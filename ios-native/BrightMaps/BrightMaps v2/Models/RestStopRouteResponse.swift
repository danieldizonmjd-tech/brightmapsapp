import CoreLocation
import Foundation

struct RestStopRouteResponse: Decodable, Equatable {
    let baseRouteID: String
    let restStops: [RestStopRouteStop]
    let updatedEncodedPolyline: String
    let updatedTotalDurationLabel: String
    let updatedTotalDistanceLabel: String
    let stopAddedTimeLabel: String

    var foundStops: [RestStopRouteStop] {
        restStops.filter { !$0.noStopFound }
    }

    var updatedPolylineCoordinates: [CLLocationCoordinate2D] {
        GooglePolylineCodec.decode(updatedEncodedPolyline)
    }

    enum CodingKeys: String, CodingKey {
        case baseRouteID = "base_route_id"
        case restStops = "rest_stops"
        case updatedEncodedPolyline = "updated_encoded_polyline"
        case updatedTotalDurationLabel = "updated_total_duration_label"
        case updatedTotalDistanceLabel = "updated_total_distance_label"
        case stopAddedTimeLabel = "stop_added_time_label"
    }
}

struct RestStopRouteStop: Identifiable, Decodable, Equatable {
    let stopIndex: Int
    let targetElapsedLabel: String
    let name: String
    let placeTypeLabel: String
    let location: RestStopCoordinate
    let walkingDetourLabel: String
    let isOpenNow: Bool?
    let openingHoursLabel: String?
    let isWheelchairAccessible: Bool?
    let accessibilityLabel: String?
    let hasFee: Bool?
    let feeLabel: String?
    let source: String
    let placeID: String?
    let osmID: Int?
    let noStopFound: Bool
    let noStopLabel: String?

    var id: String {
        placeID ?? osmID.map { "osm-\($0)" } ?? "rest-stop-\(stopIndex)"
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: location.lat, longitude: location.lng)
    }

    var legacyMapStop: RestStop? {
        guard !noStopFound else { return nil }
        return RestStop(
            id: id,
            kind: .restroom,
            name: name,
            lat: location.lat,
            lng: location.lng,
            distanceToRouteMeters: 0,
            distanceAlongRouteMeters: Double(stopIndex),
            routeProgress: 0,
            comfortTags: compactTags
        )
    }

    private var compactTags: [String] {
        var tags = ["restroom"]
        if let openingHoursLabel { tags.append(openingHoursLabel) }
        if let feeLabel { tags.append(feeLabel) }
        if let accessibilityLabel { tags.append(accessibilityLabel) }
        return tags
    }

    enum CodingKeys: String, CodingKey {
        case stopIndex = "stop_index"
        case targetElapsedLabel = "target_elapsed_label"
        case name
        case placeTypeLabel = "place_type_label"
        case location
        case walkingDetourLabel = "walking_detour_label"
        case isOpenNow = "is_open_now"
        case openingHoursLabel = "opening_hours_label"
        case isWheelchairAccessible = "is_wheelchair_accessible"
        case accessibilityLabel = "accessibility_label"
        case hasFee = "has_fee"
        case feeLabel = "fee_label"
        case source
        case placeID = "place_id"
        case osmID = "osm_id"
        case noStopFound = "no_stop_found"
        case noStopLabel = "no_stop_label"
    }
}

struct RestStopCoordinate: Decodable, Equatable {
    let lat: Double
    let lng: Double
}

extension RestStopRouteStop {
    static let preview = RestStopRouteStop(
        stopIndex: 1,
        targetElapsedLabel: "Around 30 minutes in",
        name: "Piedmont Park",
        placeTypeLabel: "Park",
        location: RestStopCoordinate(lat: 33.785, lng: -84.373),
        walkingDetourLabel: "Right on your route",
        isOpenNow: true,
        openingHoursLabel: "Open until 9 PM",
        isWheelchairAccessible: true,
        accessibilityLabel: "Wheelchair accessible",
        hasFee: false,
        feeLabel: "Free",
        source: "google",
        placeID: "preview",
        osmID: nil,
        noStopFound: false,
        noStopLabel: nil
    )
}

enum GooglePolylineCodec {
    static func encode(_ coordinates: [CLLocationCoordinate2D]) -> String {
        GooglePolylineEncoder.encode(coordinates)
    }

    static func decode(_ encoded: String) -> [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        var index = encoded.startIndex
        var lat = 0
        var lng = 0

        while index < encoded.endIndex {
            func nextValue() -> Int {
                var result = 0
                var shift = 0
                while index < encoded.endIndex {
                    let byte = Int(encoded[index].asciiValue ?? 63) - 63
                    index = encoded.index(after: index)
                    result |= (byte & 0x1F) << shift
                    shift += 5
                    if byte < 0x20 { break }
                }
                return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
            }

            lat += nextValue()
            lng += nextValue()
            coords.append(
                CLLocationCoordinate2D(
                    latitude: Double(lat) / 1e5,
                    longitude: Double(lng) / 1e5
                )
            )
        }

        return coords
    }
}
