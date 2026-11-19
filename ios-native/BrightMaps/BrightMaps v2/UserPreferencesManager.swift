import Foundation
import Observation

@Observable
final class UserPreferencesManager {
    static let shared = UserPreferencesManager()

    private let defaults = UserDefaults.standard
    private let pollenKey = "brightmaps.pollen_profile"
    private let skinTypeKey = "brightmaps.fitzpatrick_type"

    var shadeWeight: Double = 0.30
    var uvWeight: Double = 0.10
    var pollenWeight: Double = 0.10
    var aqiWeight: Double = 0.15
    var noiseWeight: Double = 0.15
    var greenSpaceWeight: Double = 0.10
    var infrastructureWeight: Double = 0.05
    var crowdDensityWeight: Double = 0.05
    var pollenProfile: UserPollenProfile = UserPollenProfile()
    var fitzpatrickType: FitzpatrickType = .type3

    private init() {
        load()
    }

    @MainActor
    var cpcsWeights: [String: Double] {
        guard FeatureGate.isEnabled(.comfortPreferences) else { return [:] }
        return [
            "shade": shadeWeight,
            "uv": uvWeight,
            "pollen": pollenWeight,
            "aqi": aqiWeight,
            "noise": noiseWeight,
            "green_space": greenSpaceWeight,
            "infrastructure": infrastructureWeight,
            "crowd_density": crowdDensityWeight,
        ]
    }

    func save() {
        defaults.set(shadeWeight, forKey: "brightmaps.weight.shade")
        defaults.set(uvWeight, forKey: "brightmaps.weight.uv")
        defaults.set(pollenWeight, forKey: "brightmaps.weight.pollen")
        defaults.set(aqiWeight, forKey: "brightmaps.weight.aqi")
        defaults.set(noiseWeight, forKey: "brightmaps.weight.noise")
        defaults.set(greenSpaceWeight, forKey: "brightmaps.weight.green_space")
        defaults.set(infrastructureWeight, forKey: "brightmaps.weight.infrastructure")
        defaults.set(crowdDensityWeight, forKey: "brightmaps.weight.crowd_density")
        if let pollenData = try? JSONEncoder().encode(pollenProfile) {
            defaults.set(pollenData, forKey: pollenKey)
        }
        defaults.set(fitzpatrickType.rawValue, forKey: skinTypeKey)
    }

    func load() {
        shadeWeight = defaults.object(forKey: "brightmaps.weight.shade") as? Double ?? shadeWeight
        uvWeight = defaults.object(forKey: "brightmaps.weight.uv") as? Double ?? uvWeight
        pollenWeight = defaults.object(forKey: "brightmaps.weight.pollen") as? Double ?? pollenWeight
        aqiWeight = defaults.object(forKey: "brightmaps.weight.aqi") as? Double ?? aqiWeight
        noiseWeight = defaults.object(forKey: "brightmaps.weight.noise") as? Double ?? noiseWeight
        greenSpaceWeight = defaults.object(forKey: "brightmaps.weight.green_space") as? Double ?? greenSpaceWeight
        infrastructureWeight = defaults.object(forKey: "brightmaps.weight.infrastructure") as? Double ?? infrastructureWeight
        crowdDensityWeight = defaults.object(forKey: "brightmaps.weight.crowd_density") as? Double ?? crowdDensityWeight
        if let data = defaults.data(forKey: pollenKey),
           let decoded = try? JSONDecoder().decode(UserPollenProfile.self, from: data) {
            pollenProfile = decoded
        }
        if let skinType = FitzpatrickType(rawValue: defaults.integer(forKey: skinTypeKey)) {
            fitzpatrickType = skinType
        }
    }
}
