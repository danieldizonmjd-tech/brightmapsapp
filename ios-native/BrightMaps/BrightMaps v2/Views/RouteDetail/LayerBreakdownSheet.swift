import SwiftUI

struct LayerBreakdownSheet: View {
    let layers: [RouteLayerScore]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("What Shapes This Route")
                        .font(.custom("Fraunces", size: 24).weight(.semibold))
                        .foregroundStyle(Color(hex: "#1C3A2B"))

                    ForEach(layers) { layer in
                        LayerBreakdownRow(layer: layer)
                    }
                }
                .padding(20)
            }
            .background(Color(hex: "#F0F5F0").ignoresSafeArea())
        }
    }
}

private struct LayerBreakdownRow: View {
    let layer: RouteLayerScore

    private var icon: String {
        switch layer.layer {
        case "shade": return "tree.fill"
        case "safety": return "shield.fill"
        case "noise": return "speaker.wave.2.fill"
        case "aqi": return "wind"
        case "green_space": return "leaf.fill"
        case "infrastructure": return "figure.walk"
        default: return "circle.grid.2x2.fill"
        }
    }

    private var tint: Color {
        switch layer.score {
        case 80...100: return Color(hex: "#0F6E56")
        case 55...79: return Color(hex: "#D4A843")
        default: return Color(hex: "#BA7517")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(layer.label)
                .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                .foregroundStyle(Color(hex: "#1C3A2B"))
                .frame(width: 110, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: "#D8E8D8"))
                    Capsule().fill(tint).frame(width: proxy.size.width * CGFloat(layer.score) / 100)
                }
            }
            .frame(height: 6)
            Text("\(layer.score)")
                .font(.custom("Fraunces", size: 17).weight(.semibold))
                .foregroundStyle(Color(hex: "#1C3A2B"))
            Text(layer.contributionLabel)
                .font(.custom("Plus Jakarta Sans", size: 12))
                .foregroundStyle(Color(hex: "#5A7A5A"))
                .frame(width: 64, alignment: .leading)
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "#D8E8D8"), lineWidth: 0.5))
    }
}

#Preview {
    LayerBreakdownSheet(layers: [
        RouteLayerScore(layer: "shade", label: "Shade", score: 74, weight: 0.25, contributionLabel: "Fair"),
        RouteLayerScore(layer: "aqi", label: "Air", score: 88, weight: 0.15, contributionLabel: "Good")
    ])
}
