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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(type.color)

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(type.color)
                Text(label)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(type.color.opacity(0.75))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(type.color.opacity(0.12))
        .clipShape(Capsule())
    }
}

#Preview {
    HStack(spacing: 8) {
        EnvironmentBadge(type: .shade, value: "68%", label: "Shade")
        EnvironmentBadge(type: .aqi,   value: "42",  label: "Good")
        EnvironmentBadge(type: .noise, value: "Low", label: "Noise")
    }
    .padding()
}
