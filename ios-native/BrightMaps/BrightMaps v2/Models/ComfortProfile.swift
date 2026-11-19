import Foundation

struct ComfortProfile: Codable, Equatable {
    var overheatsEasily: Bool = false
    var hasRespiratorySensitivity: Bool = false
    var hasPollenAllergy: Bool = false
    var walksWithChildren: Bool = false
    var prefersQuiet: Bool = false
    var accessibilityNeeds: Bool = false

    enum CodingKeys: String, CodingKey {
        case overheatsEasily = "overheats_easily"
        case hasRespiratorySensitivity = "has_respiratory_sensitivity"
        case hasPollenAllergy = "has_pollen_allergy"
        case walksWithChildren = "walks_with_children"
        case prefersQuiet = "prefers_quiet"
        case accessibilityNeeds = "accessibility_needs"
    }
}

struct ComfortProfileResponse: Codable {
    let profile: ComfortProfile
    let weights: [String: Double]
    let statusLabel: String

    enum CodingKeys: String, CodingKey {
        case profile, weights
        case statusLabel = "status_label"
    }
}

enum ComfortProfileMockData {
    static let tuned = ComfortProfile(
        overheatsEasily: true,
        hasRespiratorySensitivity: true,
        hasPollenAllergy: false,
        walksWithChildren: false,
        prefersQuiet: true,
        accessibilityNeeds: false
    )
}
