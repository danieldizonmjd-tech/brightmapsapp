import SwiftUI

struct OnTransitScreen: View {
    @ObservedObject var session: TransitNavigationSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.currentLegTitle)
                .font(.custom("Fraunces", size: 22).weight(.bold))
                .foregroundStyle(Color.bmText)

            Text(session.estimatedStopsRemainingLabel)
                .font(.brightSubhead.weight(.black))
                .foregroundStyle(Color(hex: "#0F6E56"))

            Text(session.exitStopLabel)
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.bmTextSecond)

            Divider()

            Text(session.nextWalkingLegLabel)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(Color(hex: "#BA7517"))
        }
        .padding(18)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.bmBorder, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.10), radius: 12, y: 6)
        .padding()
    }
}

#Preview {
    OnTransitScreen(session: TransitNavigationSession(route: TransitMockData.oneTransfer))
        .background(Color.bmBackground)
}
