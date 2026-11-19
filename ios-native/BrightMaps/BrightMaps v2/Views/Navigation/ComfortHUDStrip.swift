import SwiftUI

struct ComfortHUDStrip: View {
    let badges: [ComfortBadge]
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isLocked {
                lockedStrip
            } else {
                ForEach(Array(badges.prefix(3))) { badge in
                    ComfortBadgePill(badge: badge)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }

    private var lockedStrip: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.fill")
            Text("Comfort data — BrightMaps Pro")
        }
        .font(.custom("Plus Jakarta Sans", size: 12).italic())
        .foregroundStyle(Color.gray)
    }
}

private struct ComfortBadgePill: View {
    let badge: ComfortBadge

    private var tint: Color {
        switch badge.severity {
        case "good": return Color(hex: "#0F6E56")
        case "moderate": return Color(hex: "#D4A843")
        default: return Color(hex: "#C0392B")
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: badge.iconName)
                .foregroundStyle(tint)
            Text(badge.label)
                .foregroundStyle(Color(hex: "#1C3A2B"))
                .minimumScaleFactor(0.75)
        }
        .font(.custom("Plus Jakarta Sans", size: 11).weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.72), in: Capsule())
    }
}

#Preview {
    ComfortHUDStrip(
        badges: [
            ComfortBadge(layer: "shade", iconName: "tree.fill", label: "Mostly shaded", severity: "good"),
            ComfortBadge(layer: "aqi", iconName: "wind", label: "Air feels steady", severity: "good"),
            ComfortBadge(layer: "green", iconName: "leaf.fill", label: "Green path", severity: "good")
        ],
        isLocked: false
    )
    .padding()
    .background(Color(hex: "#1C3A2B"))
}
