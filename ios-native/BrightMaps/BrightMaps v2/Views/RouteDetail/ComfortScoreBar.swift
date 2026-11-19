import SwiftUI

struct RouteComfortScoreBar: View {
    let score: Int
    let label: String
    let nudge: String?
    var onTap: () -> Void = {}

    private var clampedScore: Int { max(0, min(100, score)) }
    private var fillColor: Color {
        switch clampedScore {
        case 85...100: return Color(hex: "#0F6E56")
        case 70...84: return Color(hex: "#5A9E87")
        case 55...69: return Color(hex: "#D4A843")
        case 40...54: return Color(hex: "#BA7517")
        default: return Color(hex: "#C0392B")
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18))
                            Capsule()
                                .fill(fillColor)
                                .frame(width: proxy.size.width * CGFloat(clampedScore) / 100)
                        }
                    }
                    .frame(height: 6)

                    Text("\(clampedScore)")
                        .font(.custom("Fraunces", size: 22).weight(.medium))
                        .foregroundStyle(Color(hex: "#1C3A2B"))

                    Text(label)
                        .font(.custom("Plus Jakarta Sans", size: 13))
                        .foregroundStyle(Color.white.opacity(0.78))
                }

                if let nudge, !nudge.isEmpty {
                    Text(nudge)
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(Color(hex: "#D4A843"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Comfort score \(clampedScore), \(label)")
    }
}

#Preview {
    RouteComfortScoreBar(score: 74, label: "Very comfortable", nudge: "Limited shade on this route")
        .padding()
        .background(Color(hex: "#1C3A2B"))
}
