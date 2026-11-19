import SwiftUI

struct ConditionTile: View {
    let icon: String
    let headline: String
    let subline: String
    let severity: String
    let onTap: () -> Void

    private var tileBackground: Color {
        switch severity {
        case "good", "low", "comfortable": return Color(hex: "#0F6E56").opacity(0.08)
        case "moderate", "warm": return Color(hex: "#D4A843").opacity(0.10)
        case "poor", "high", "hot": return Color(hex: "#C0392B").opacity(0.08)
        default: return Color(.systemGray6)
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(severityColor(severity))
                Text(headline)
                    .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                    .foregroundStyle(Color(hex: "#1C3A2B"))
                    .minimumScaleFactor(0.8)
                Text(subline)
                    .font(.custom("Plus Jakarta Sans", size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 10)
            .background(tileBackground, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    HStack {
        ConditionTile(icon: "wind", headline: "AQI Good", subline: "Clean air", severity: "good") {}
        ConditionTile(icon: "allergens", headline: "Pollen", subline: "Moderate", severity: "moderate") {}
        ConditionTile(icon: "thermometer.medium", headline: "Feels warm", subline: "Warm", severity: "warm") {}
    }
    .padding()
}

