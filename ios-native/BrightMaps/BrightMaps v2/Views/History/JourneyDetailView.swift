import SwiftUI

struct JourneyDetailView: View {
    let journey: JourneyPreview

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(journey.destinationLabel)
                    .font(.custom("Fraunces", size: 28).weight(.semibold))
                    .foregroundStyle(Color(hex: "#1C3A2B"))
                Text(journey.completedAtLabel)
                    .font(.custom("Plus Jakarta Sans", size: 13))
                    .foregroundStyle(Color(hex: "#5A7A5A"))

                RouteComfortScoreBar(
                    score: journey.comfortScore,
                    label: journey.comfortLabel,
                    nudge: "Your completed route comfort summary"
                )
            }
            .padding(20)
        }
        .background(Color(hex: "#F0F5F0").ignoresSafeArea())
    }
}

#Preview {
    JourneyDetailView(journey: JourneyHistoryMockData.preview)
}
