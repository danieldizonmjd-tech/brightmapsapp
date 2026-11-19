import Foundation

struct UserPollenProfile: Codable, Equatable {
    var treeSensitivity: PollenSensitivity = .moderate
    var grassSensitivity: PollenSensitivity = .none
    var weedSensitivity: PollenSensitivity = .none
    var specificTriggers: [String] = []

    enum PollenSensitivity: String, Codable, CaseIterable, Identifiable {
        case none = "None"
        case mild = "Mild"
        case moderate = "Moderate"
        case severe = "Severe"

        var id: String { rawValue }

        var routingWeight: Double {
            switch self {
            case .none: return 0.0
            case .mild: return 0.25
            case .moderate: return 0.5
            case .severe: return 1.0
            }
        }

        var displayDescription: String {
            switch self {
            case .none: return "Not sensitive"
            case .mild: return "Mild sensitivity"
            case .moderate: return "Moderate — symptoms at high levels"
            case .severe: return "Severe — symptoms at any level"
            }
        }
    }
}
