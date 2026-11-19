import Foundation

struct EnvironmentConditions {
    let aqi: Int
    let aqiLabel: String
    let shadePercent: Int
    let noiseLevel: String
    let uvIndex: Int

    static let placeholder = EnvironmentConditions(
        aqi: 42,
        aqiLabel: "Good",
        shadePercent: 68,
        noiseLevel: "Low",
        uvIndex: 6
    )
}
