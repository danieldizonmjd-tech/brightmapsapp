import Foundation

struct ShadeRouteRequest: Encodable {
    let coordinates: [[Double]]
    let datetimeUtc: String?

    enum CodingKeys: String, CodingKey {
        case coordinates
        case datetimeUtc = "datetime_utc"
    }
}

struct ShadeRouteResponse: Decodable {
    let segments: [ShadeSegmentResponse]
    let computedAtUtc: String
    let solarElevationDeg: Double
    let isDaylight: Bool

    enum CodingKeys: String, CodingKey {
        case segments
        case computedAtUtc = "computed_at_utc"
        case solarElevationDeg = "solar_elevation_deg"
        case isDaylight = "is_daylight"
    }
}

struct ShadeSegmentResponse: Decodable {
    let index: Int
    let shadePercent: Double
    let shadeSource: ShadeSource
    let confidence: Double
    let buildingShadePct: Double
    let canopyShadePct: Double
    let shadowPolygonGeoJSON: String?

    enum CodingKeys: String, CodingKey {
        case index
        case shadePercent = "shade_percent"
        case shadeSource = "shade_source"
        case confidence
        case buildingShadePct = "building_shade_pct"
        case canopyShadePct = "canopy_shade_pct"
        case shadowPolygonGeoJSON = "shadow_polygon_geojson"
    }
}

extension Notification.Name {
    static let shadeDataRefreshed = Notification.Name("brightmaps.shadeDataRefreshed")
}
