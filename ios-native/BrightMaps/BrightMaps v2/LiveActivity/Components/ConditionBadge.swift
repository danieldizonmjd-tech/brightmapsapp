import SwiftUI

struct ConditionBadge: View {
    let label: String
    let severity: String

    private var badgeColor: Color {
        switch severity {
        case "good", "low", "comfortable": return Color(hex: "#0F6E56").opacity(0.18)
        case "moderate", "warm": return Color(hex: "#D4A843").opacity(0.20)
        case "poor", "high", "hot": return Color(hex: "#C0392B").opacity(0.16)
        default: return Color.white.opacity(0.1)
        }
    }

    var body: some View {
        Text(label)
            .font(.custom("Plus Jakarta Sans", size: 10).weight(.medium))
            .foregroundStyle(severityColor(severity))
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(badgeColor, in: Capsule())
    }
}

#Preview {
    HStack {
        ConditionBadge(label: "AQI Good", severity: "good")
        ConditionBadge(label: "Pollen Moderate", severity: "moderate")
        ConditionBadge(label: "Feels warm", severity: "warm")
    }
    .padding()
}

