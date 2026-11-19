import SwiftUI

// MARK: - RouteOptionCard
struct RouteOptionCard: View {
    var route: Route
    @Binding var isSelected: Bool
    var onSelect: () -> Void

    @State private var isPressed = false

    var body: some View {
        Button(action: {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                onSelect()
            }
        }) {
            HStack(spacing: 0) {
                // Left accent bar
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(route.type.accentColor)
                    .frame(width: 4)
                    .padding(.vertical, 2)

                // Left info block
                VStack(alignment: .leading, spacing: 4) {
                    Text(route.type.displayName)
                        .font(.brightSubhead)
                        .foregroundStyle(Color.labelPrimary)

                    // Time delta pill
                    Text(route.type.timeDelta)
                        .font(.brightMicro)
                        .fontWeight(.medium)
                        .foregroundStyle(route.type.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(route.type.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                }
                .padding(.leading, 14)
                .frame(minWidth: 100, alignment: .leading)

                Spacer()

                // Center: score bars
                VStack(spacing: 7) {
                    ScoreBar(label: "Shade", score: route.shadeScore, index: 0)
                    ScoreBar(label: "Air",   score: max(0, 100 - route.aqiScore), index: 1)
                    ScoreBar(label: "Noise", score: max(0, 100 - route.noiseScore), index: 2)
                }
                .frame(width: 130)

                Spacer()

                // Right: duration + distance + badge
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 3) {
                        Image(systemName: "figure.walk")
                            .font(.system(size: 10))
                        Text("\(route.durationMinutes) min")
                            .font(.brightSubhead)
                    }
                    .foregroundStyle(Color.labelPrimary)

                    Text(String(format: "%.1f mi", route.distanceMiles))
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)

                    if route.isRecommended {
                        Text("Best")
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.forestGreen)
                            .clipShape(Capsule())
                    }
                }
                .padding(.trailing, 14)
            }
            .padding(.vertical, 14)
            .background(
                ZStack {
                    Color.cardBackground
                    if isSelected {
                        Color.forestGreen.opacity(0.04)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.forestGreen : Color.clear,
                        lineWidth: 2
                    )
            )
            .shadow(
                color: isSelected
                    ? Color.forestGreen.opacity(0.2)
                    : ShadowToken.card.color,
                radius: isSelected ? 14 : ShadowToken.card.radius,
                x: 0,
                y: isSelected ? 6 : ShadowToken.card.y
            )
            .scaleEffect(isPressed ? 0.97 : 1.0)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed { withAnimation(.spring(response: 0.2)) { isPressed = true } }
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.3)) { isPressed = false }
                }
        )
    }
}

#Preview {
    @Previewable @State var selected = Route.sampleRoutes[0].id

    VStack(spacing: 12) {
        ForEach(Route.sampleRoutes) { route in
            RouteOptionCard(
                route: route,
                isSelected: .constant(route.id == selected),
                onSelect: { selected = route.id }
            )
        }
    }
    .padding()
    .background(Color.sheetBackground)
}
