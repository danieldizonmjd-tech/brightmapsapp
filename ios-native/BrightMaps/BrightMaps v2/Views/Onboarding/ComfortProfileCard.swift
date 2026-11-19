import SwiftUI

struct ComfortProfileCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Text(icon)
                    .font(.system(size: 28))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.custom("Plus Jakarta Sans", size: 15).weight(.semibold))
                        .foregroundStyle(Color(hex: "#1C3A2B"))
                    Text(subtitle)
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(Color(hex: "#5A7A5A"))
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color(hex: "#0F6E56") : Color(hex: "#D8E8D8"))
            }
            .padding(16)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isSelected ? Color(hex: "#0F6E56") : Color(hex: "#D8E8D8"), lineWidth: isSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ComfortProfileCard(icon: "🌡️", title: "I overheat easily", subtitle: "Shade matters a lot to me", isSelected: true, onTap: {})
        .padding()
        .background(Color(hex: "#F0F5F0"))
}
