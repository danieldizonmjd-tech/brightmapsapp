import CoreLocation
import Foundation

struct RouteSegment: Codable, Identifiable, Equatable {
    let id: UUID
    let coordinates: [CLLocationCoordinate2D]
    let distanceMiles: Double
    var shadePercent: Double
    var shadeSource: ShadeSource
    var shadeConfidence: Double
    var buildingShadePct: Double
    var canopyShadePct: Double
    var shadowPolygonGeoJSON: String?
    let gradePercent: Double
    let surfaceType: SurfaceType
    let noiseDB: Int
    let canopyPercent: Double
    let aqiEstimate: Int
    let isExposed: Bool

    enum SurfaceType: String, Codable {
        case paved, unpaved, gravel, stairs, crosswalk, bridge
    }

    enum ShadeCoverage {
        case shaded, partial, exposed
    }

    enum GradeSeverity {
        case flat, moderate, steep, extreme
    }

    var shadeCoverage: ShadeCoverage {
        switch shadePercent {
        case 65...:
            return .shaded
        case 35..<65:
            return .partial
        default:
            return .exposed
        }
    }

    var gradeSeverity: GradeSeverity {
        switch abs(gradePercent) {
        case 12...:
            return .extreme
        case 8..<12:
            return .steep
        case 4..<8:
            return .moderate
        default:
            return .flat
        }
    }

    init(
        id: UUID = UUID(),
        coordinates: [CLLocationCoordinate2D],
        distanceMiles: Double,
        shadePercent: Double,
        gradePercent: Double,
        surfaceType: SurfaceType,
        noiseDB: Int,
        canopyPercent: Double,
        aqiEstimate: Int,
        isExposed: Bool? = nil,
        shadeSource: ShadeSource = .none,
        shadeConfidence: Double = 1.0,
        buildingShadePct: Double = 0,
        canopyShadePct: Double = 0,
        shadowPolygonGeoJSON: String? = nil
    ) {
        self.id = id
        self.coordinates = coordinates
        self.distanceMiles = distanceMiles
        self.shadePercent = shadePercent
        self.shadeSource = shadeSource
        self.shadeConfidence = shadeConfidence
        self.buildingShadePct = buildingShadePct
        self.canopyShadePct = canopyShadePct
        self.shadowPolygonGeoJSON = shadowPolygonGeoJSON
        self.gradePercent = gradePercent
        self.surfaceType = surfaceType
        self.noiseDB = noiseDB
        self.canopyPercent = canopyPercent
        self.aqiEstimate = aqiEstimate
        self.isExposed = isExposed ?? (shadePercent < 25)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case coordinates
        case distanceMiles = "distance_miles"
        case shadePercent = "shade_percent"
        case shadeSource = "shade_source"
        case shadeConfidence = "confidence"
        case buildingShadePct = "building_shade_pct"
        case canopyShadePct = "canopy_shade_pct"
        case shadowPolygonGeoJSON = "shadow_polygon_geojson"
        case gradePercent = "grade_percent"
        case surfaceType = "surface_type"
        case noiseDB = "noise_db"
        case canopyPercent = "canopy_percent"
        case aqiEstimate = "aqi_estimate"
        case isExposed = "is_exposed"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        coordinates = try MapCoordinateCoding.decodeCoordinates(from: c, forKey: .coordinates)
        distanceMiles = try c.decodeIfPresent(Double.self, forKey: .distanceMiles)
            ?? coordinates.distanceMiles()
        shadePercent = try c.decodeIfPresent(Double.self, forKey: .shadePercent) ?? 0
        shadeSource = try c.decodeIfPresent(ShadeSource.self, forKey: .shadeSource) ?? .none
        shadeConfidence = try c.decodeIfPresent(Double.self, forKey: .shadeConfidence) ?? 1.0
        buildingShadePct = try c.decodeIfPresent(Double.self, forKey: .buildingShadePct) ?? 0
        canopyShadePct = try c.decodeIfPresent(Double.self, forKey: .canopyShadePct) ?? 0
        shadowPolygonGeoJSON = try c.decodeIfPresent(String.self, forKey: .shadowPolygonGeoJSON)
        gradePercent = try c.decodeIfPresent(Double.self, forKey: .gradePercent) ?? 0
        surfaceType = try c.decodeIfPresent(SurfaceType.self, forKey: .surfaceType) ?? .paved
        noiseDB = try c.decodeIfPresent(Int.self, forKey: .noiseDB) ?? 0
        canopyPercent = try c.decodeIfPresent(Double.self, forKey: .canopyPercent) ?? shadePercent
        aqiEstimate = try c.decodeIfPresent(Int.self, forKey: .aqiEstimate) ?? 0
        isExposed = try c.decodeIfPresent(Bool.self, forKey: .isExposed) ?? (shadePercent < 25)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try MapCoordinateCoding.encode(coordinates: coordinates, into: &c, forKey: .coordinates)
        try c.encode(distanceMiles, forKey: .distanceMiles)
        try c.encode(shadePercent, forKey: .shadePercent)
        try c.encode(shadeSource, forKey: .shadeSource)
        try c.encode(shadeConfidence, forKey: .shadeConfidence)
        try c.encode(buildingShadePct, forKey: .buildingShadePct)
        try c.encode(canopyShadePct, forKey: .canopyShadePct)
        try c.encodeIfPresent(shadowPolygonGeoJSON, forKey: .shadowPolygonGeoJSON)
        try c.encode(gradePercent, forKey: .gradePercent)
        try c.encode(surfaceType, forKey: .surfaceType)
        try c.encode(noiseDB, forKey: .noiseDB)
        try c.encode(canopyPercent, forKey: .canopyPercent)
        try c.encode(aqiEstimate, forKey: .aqiEstimate)
        try c.encode(isExposed, forKey: .isExposed)
    }
}

enum MapCoordinateCoding {
    static func decodeCoordinates<K: CodingKey>(
        from container: KeyedDecodingContainer<K>,
        forKey key: K
    ) throws -> [CLLocationCoordinate2D] {
        if let rawPairs = try? container.decode([[Double]].self, forKey: key) {
            return rawPairs.compactMap { pair in
                guard pair.count >= 2 else { return nil }
                return CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1])
            }
        }
        return try container.decode([CLLocationCoordinate2D].self, forKey: key)
    }

    static func decodeCoordinate<K: CodingKey>(
        from container: KeyedDecodingContainer<K>,
        forKey key: K
    ) throws -> CLLocationCoordinate2D {
        if let pair = try? container.decode([Double].self, forKey: key), pair.count >= 2 {
            return CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1])
        }
        return try container.decode(CLLocationCoordinate2D.self, forKey: key)
    }

    static func encode<K: CodingKey>(
        coordinates: [CLLocationCoordinate2D],
        into container: inout KeyedEncodingContainer<K>,
        forKey key: K
    ) throws {
        try container.encode(coordinates.map { [$0.latitude, $0.longitude] }, forKey: key)
    }

    static func encode<K: CodingKey>(
        coordinate: CLLocationCoordinate2D,
        into container: inout KeyedEncodingContainer<K>,
        forKey key: K
    ) throws {
        try container.encode([coordinate.latitude, coordinate.longitude], forKey: key)
    }
}

extension Array where Element == CLLocationCoordinate2D {
    var midpoint: CLLocationCoordinate2D? {
        guard !isEmpty else { return nil }
        return self[count / 2]
    }

    func distanceMiles() -> Double {
        guard count > 1 else { return 0 }
        let meters = zip(self, dropFirst()).reduce(0.0) { partial, pair in
            partial + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
        }
        return meters / 1609.344
    }
}
