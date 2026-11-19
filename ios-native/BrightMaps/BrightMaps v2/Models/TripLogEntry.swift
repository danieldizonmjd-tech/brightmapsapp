import Foundation
import CoreLocation

struct TripLogEntry: Identifiable, Codable {
    var id: UUID = UUID()
    var routeName: String
    var originName: String
    var destinationName: String
    var startedAt: Date
    var endedAt: Date
    var distanceMiles: Double
    var durationMinutes: Int
    var averageShadePercent: Double
    var averageComfortScore: Int
    var caloriesBurned: Int
    var averageSpeedMPH: Double
    var peakGradePercent: Double
    var transportMode: String
    var weatherSummary: String
    var encodedPolyline: String
    var notes: String = ""
    var dominantShadeSource: String = ""
    var shadeDataConfidence: Double = 1.0

    var durationFormatted: String {
        durationMinutes >= 60
            ? "\(durationMinutes / 60)h \(durationMinutes % 60)m"
            : "\(durationMinutes)m"
    }

    var distanceFormatted: String {
        String(format: "%.1f mi", distanceMiles)
    }
}

extension TripLogEntry {
    enum CodingKeys: String, CodingKey {
        case id
        case routeName
        case originName
        case destinationName
        case startedAt
        case endedAt
        case distanceMiles
        case durationMinutes
        case averageShadePercent
        case averageComfortScore
        case caloriesBurned
        case averageSpeedMPH
        case peakGradePercent
        case transportMode
        case weatherSummary
        case encodedPolyline
        case notes
        case dominantShadeSource
        case shadeDataConfidence
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        routeName = try c.decode(String.self, forKey: .routeName)
        originName = try c.decode(String.self, forKey: .originName)
        destinationName = try c.decode(String.self, forKey: .destinationName)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decode(Date.self, forKey: .endedAt)
        distanceMiles = try c.decode(Double.self, forKey: .distanceMiles)
        durationMinutes = try c.decode(Int.self, forKey: .durationMinutes)
        averageShadePercent = try c.decode(Double.self, forKey: .averageShadePercent)
        averageComfortScore = try c.decode(Int.self, forKey: .averageComfortScore)
        caloriesBurned = try c.decode(Int.self, forKey: .caloriesBurned)
        averageSpeedMPH = try c.decode(Double.self, forKey: .averageSpeedMPH)
        peakGradePercent = try c.decode(Double.self, forKey: .peakGradePercent)
        transportMode = try c.decode(String.self, forKey: .transportMode)
        weatherSummary = try c.decode(String.self, forKey: .weatherSummary)
        encodedPolyline = try c.decode(String.self, forKey: .encodedPolyline)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        dominantShadeSource = try c.decodeIfPresent(String.self, forKey: .dominantShadeSource) ?? ""
        shadeDataConfidence = try c.decodeIfPresent(Double.self, forKey: .shadeDataConfidence) ?? 1.0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(routeName, forKey: .routeName)
        try c.encode(originName, forKey: .originName)
        try c.encode(destinationName, forKey: .destinationName)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(endedAt, forKey: .endedAt)
        try c.encode(distanceMiles, forKey: .distanceMiles)
        try c.encode(durationMinutes, forKey: .durationMinutes)
        try c.encode(averageShadePercent, forKey: .averageShadePercent)
        try c.encode(averageComfortScore, forKey: .averageComfortScore)
        try c.encode(caloriesBurned, forKey: .caloriesBurned)
        try c.encode(averageSpeedMPH, forKey: .averageSpeedMPH)
        try c.encode(peakGradePercent, forKey: .peakGradePercent)
        try c.encode(transportMode, forKey: .transportMode)
        try c.encode(weatherSummary, forKey: .weatherSummary)
        try c.encode(encodedPolyline, forKey: .encodedPolyline)
        try c.encode(notes, forKey: .notes)
        try c.encode(dominantShadeSource, forKey: .dominantShadeSource)
        try c.encode(shadeDataConfidence, forKey: .shadeDataConfidence)
    }
}

enum GooglePolylineEncoder {
    static func encode(_ coordinates: [CLLocationCoordinate2D]) -> String {
        var output = ""
        var previousLatitude = 0
        var previousLongitude = 0

        for coordinate in coordinates {
            let latitude = Int((coordinate.latitude * 1e5).rounded())
            let longitude = Int((coordinate.longitude * 1e5).rounded())
            output += encodeDelta(latitude - previousLatitude)
            output += encodeDelta(longitude - previousLongitude)
            previousLatitude = latitude
            previousLongitude = longitude
        }

        return output
    }

    private static func encodeDelta(_ delta: Int) -> String {
        var value = delta < 0 ? ~(delta << 1) : delta << 1
        var encoded = ""

        while value >= 0x20 {
            let scalar = UnicodeScalar((0x20 | (value & 0x1f)) + 63)!
            encoded.append(Character(scalar))
            value >>= 5
        }

        encoded.append(Character(UnicodeScalar(value + 63)!))
        return encoded
    }
}
