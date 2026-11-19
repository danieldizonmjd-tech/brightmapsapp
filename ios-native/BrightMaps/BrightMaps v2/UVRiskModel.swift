import Foundation

enum FitzpatrickType: Int, CaseIterable, Codable, Identifiable {
    case type1 = 1
    case type2 = 2
    case type3 = 3
    case type4 = 4
    case type5 = 5
    case type6 = 6

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .type1: return "Very fair skin — always burns"
        case .type2: return "Fair skin — usually burns"
        case .type3: return "Medium skin — sometimes burns"
        case .type4: return "Olive skin — rarely burns"
        case .type5: return "Brown skin — very rarely burns"
        case .type6: return "Dark skin — never burns"
        }
    }

    func minutesToBurn(uvIndex: Double) -> Int? {
        guard uvIndex > 0 else { return nil }
        let baseMinutes: Double
        switch self {
        case .type1: baseMinutes = 67
        case .type2: baseMinutes = 100
        case .type3: baseMinutes = 200
        case .type4: baseMinutes = 300
        case .type5: baseMinutes = 400
        case .type6: baseMinutes = 500
        }
        return max(1, Int(baseMinutes / uvIndex))
    }

    func personalRiskDescription(uvIndex: Double, exposureMinutes: Int) -> String {
        guard let threshold = minutesToBurn(uvIndex: uvIndex) else {
            return "UV is negligible — no protection needed"
        }
        if exposureMinutes >= threshold {
            return "This route has more sun than is safe for your skin type — consider sunscreen or a hat"
        }
        if exposureMinutes >= threshold / 2 {
            return "Moderate sun exposure on this route — sunscreen recommended for your skin type"
        }
        return "Sun exposure on this route is within safe limits for your skin type"
    }
}
