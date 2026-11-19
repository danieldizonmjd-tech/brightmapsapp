import Foundation
import SwiftUI

struct ComfortCanvasCell: Codable, Equatable, Identifiable {
    let row: Int
    let col: Int
    let lat: Double
    let lng: Double
    let shade: Double
    let sunExposure: Double
    let comfort: Double

    var id: String { "\(row)-\(col)" }

    enum CodingKeys: String, CodingKey {
        case row, col, lat, lng, shade, comfort
        case sunExposure = "sun_exposure"
    }
}

struct ComfortCanvasData: Codable, Equatable {
    struct Bounds: Codable, Equatable {
        let south: Double
        let west: Double
        let north: Double
        let east: Double
    }

    let bbox: Bounds
    let resolution: Int
    let daylightIntensity: Double
    let generatedAt: String
    let cells: [ComfortCanvasCell]
    var nonce: UUID = UUID()

    enum CodingKeys: String, CodingKey {
        case bbox, resolution, cells
        case daylightIntensity = "daylight_intensity"
        case generatedAt = "generated_at"
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.nonce == rhs.nonce }
}

enum RouteRevealStage: Int, Equatable {
    case fastestOnly
    case comfortArriving
    case comparisonVisible
    case settled
}

struct RouteComfortComparison {
    let fastest: Route
    let comfort: Route
    let timeSavedFromSunMinutes: Int
    let extraMinutes: Int
    let comfortScore: Int
    let feelsLikeFastestF: Int
    let feelsLikeComfortF: Int
    let shadedPercent: Int
    let uvNarrative: String
    let airNarrative: String
    let effortNarrative: String
}

extension Route {
    var comfortScoreValue: Int {
        Int((((shadeScore + safetyScore + greenScore + (100 - noiseScore) + (100 - aqiScore)) / 5).rounded()))
    }

    var directSunMinutes: Int {
        Int((Double(durationMinutes) * max(0.0, 1.0 - (shadeScore / 100.0))).rounded())
    }

    var shadeMinutes: Int {
        max(0, durationMinutes - directSunMinutes)
    }

    func humanShadeSummary() -> String {
        let pct = Int(shadeScore.rounded())
        switch pct {
        case 85...: return "Stays shaded for most of your walk"
        case 70..<85: return "Keeps you comfortably covered most of the way"
        case 50..<70: return "Mixes shade with a few sunny breaks"
        default: return "Leaves you exposed for long stretches"
        }
    }

    func uvNarrative(uvIndex: Double) -> String {
        let shadeProtection = shadeScore / 100.0
        switch (uvIndex, shadeProtection) {
        case (..<3, _): return "UV exposure stays gentle"
        case (..<6, 0.7...): return "UV stays manageable under tree cover"
        case (..<8, 0.75...): return "UV protection stays high"
        case (..<8, _): return "Expect some midday sun on this route"
        case (_, 0.8...): return "High UV outside, but this route keeps it contained"
        default: return "Direct sun lingers on the exposed sections"
        }
    }

    var airNarrative: String {
        switch aqiScore {
        case ..<35: return "Air feels clean along this route"
        case ..<65: return "Air quality stays decent the whole way"
        case ..<80: return "Air gets a little rough near the busier blocks"
        default: return "Air quality is the tradeoff on this option"
        }
    }

    var effortNarrative: String {
        switch elevationGainFt {
        case ..<30: return "Mostly flat - easy stroll"
        case ..<90: return "One gentle hill - nothing tough"
        case ..<170: return "A noticeable climb is built in"
        default: return "This one is the hillier effort"
        }
    }

    func estimatedFeelsLike(tempF: Double, uvIndex: Double) -> Int {
        let sunPenalty = (1.0 - shadeScore / 100.0) * max(2.0, uvIndex * 1.45)
        let greeneryRelief = greenScore / 100.0 * 2.5
        let value = tempF + sunPenalty - greeneryRelief
        return Int(value.rounded())
    }

    func comfortComparison(against fastest: Route, tempF: Double, uvIndex: Double) -> RouteComfortComparison {
        let fasterFeels = fastest.estimatedFeelsLike(tempF: tempF, uvIndex: uvIndex)
        let comfortFeels = estimatedFeelsLike(tempF: tempF, uvIndex: uvIndex)
        return RouteComfortComparison(
            fastest: fastest,
            comfort: self,
            timeSavedFromSunMinutes: max(0, fastest.directSunMinutes - directSunMinutes),
            extraMinutes: max(0, durationMinutes - fastest.durationMinutes),
            comfortScore: comfortScoreValue,
            feelsLikeFastestF: fasterFeels,
            feelsLikeComfortF: comfortFeels,
            shadedPercent: Int(shadeScore.rounded()),
            uvNarrative: uvNarrative(uvIndex: uvIndex),
            airNarrative: airNarrative,
            effortNarrative: effortNarrative
        )
    }
}
