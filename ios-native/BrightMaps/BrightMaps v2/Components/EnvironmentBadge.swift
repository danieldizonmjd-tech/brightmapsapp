import SwiftUI

// MARK: - BadgeType
enum BadgeType {
    case shade, aqi, noise

    var label: String {
        switch self {
        case .shade: return "Shade"
        case .aqi:   return "Air"
        case .noise: return "Noise"
        }
    }

    var icon: String {
        switch self {
        case .shade: return "cloud.sun.fill"
        case .aqi:   return "wind"
        case .noise: return "ear.fill"
        }
    }

    var color: Color {
        switch self {
        case .shade: return .skyBlue
        case .aqi:   return .safeGreen
        case .noise: return .brightAmber
        }
    }
}

// MARK: - EnvironmentBadge
struct EnvironmentBadge: View {
    var type: BadgeType
    var value: String
    var label: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: type.icon)
                .font(.brightSmall.weight(.semibold))
                .foregroundStyle(type.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(type.color)
                Text(label)
                    .font(.brightNano)
                    .foregroundStyle(type.color.opacity(0.75))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(type.label): \(value) \(label)")
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(type.color.opacity(0.12))
        .clipShape(Capsule())
    }
}

#Preview {
    HStack(spacing: 8) {
        EnvironmentBadge(type: .shade, value: "Live", label: "Shade")
        EnvironmentBadge(type: .aqi,   value: "42",  label: "Good")
        EnvironmentBadge(type: .noise, value: "Low", label: "Noise")
    }
    .padding()
}
