import SwiftUI

struct TransitNavigationHUD: View {
    @ObservedObject var session: TransitNavigationSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.currentLegTitle)
                .font(.custom("Fraunces", size: 19).weight(.semibold))
                .foregroundStyle(Color.bmText)

            Text(session.nextInstruction)
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.bmTextSecond)

            Divider()

            Text(session.nextTransitEvent)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(Color(hex: "#BA7517"))
        }
        .padding(16)
        .background(Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.bmBorder, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .onChange(of: session.nextInstruction) { _, instruction in
            UIAccessibility.post(notification: .announcement, argument: instruction)
        }
    }
}

#Preview {
    TransitNavigationHUD(session: TransitNavigationSession(route: TransitMockData.oneTransfer))
        .padding()
        .background(Color.bmBackground)
}
