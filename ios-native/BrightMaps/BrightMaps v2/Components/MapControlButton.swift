import SwiftUI

// MARK: - MapControlButton
struct MapControlButton: View {
    var systemImage: String
    var action: () -> Void
    var compassBearing: Double = 0
    var isLocating: Bool = false

    @State private var isPressed = false

    var body: some View {
        Button(action: {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) { isPressed = true }
            Task {
                try? await Task.sleep(nanoseconds: 150_000_000)
                withAnimation(.spring(response: 0.2)) { isPressed = false }
            }
            action()
        }) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Color.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .fill(Color.black.opacity(isPressed ? 0.06 : 0))
                    )
                    .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                            x: ShadowToken.card.x, y: ShadowToken.card.y)

                Image(systemName: systemImage)
                    .font(.brightSubhead.weight(.medium))
                    .foregroundStyle(Color.forestGreen)
                    .rotationEffect(.degrees(systemImage == "location.north.fill" ? compassBearing : 0))
                    .scaleEffect(isPressed ? 0.88 : 1.0)
                    .symbolEffect(.pulse, isActive: isLocating)
            }
            .frame(width: IconSize.button, height: IconSize.button)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(systemImage.replacingOccurrences(of: ".", with: " ")
                                              .replacingOccurrences(of: ".fill", with: "")))
    }
}

#Preview {
    VStack(spacing: 12) {
        MapControlButton(systemImage: "location.north.fill", action: {}, compassBearing: 45)
        MapControlButton(systemImage: "location.fill", action: {}, isLocating: true)
        MapControlButton(systemImage: "plus", action: {})
    }
    .padding()
    .background(Color.sheetBackground)
}
