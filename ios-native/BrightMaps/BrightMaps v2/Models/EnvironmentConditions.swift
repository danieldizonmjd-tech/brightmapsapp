import Foundation

struct EnvironmentConditions {
    let aqi: Int
    let aqiLabel: String
    let shadePercent: Int
    let noiseLevel: String
    let uvIndex: Int

    static let placeholder = EnvironmentConditions(
        aqi: 0,
        aqiLabel: "Live",
        shadePercent: 0,
        noiseLevel: "Live",
        uvIndex: 0
    )
}
