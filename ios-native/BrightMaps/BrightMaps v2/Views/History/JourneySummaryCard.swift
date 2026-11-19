import SwiftUI

struct JourneySummaryCard: View {
    let summary: JourneySummaryResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(summary.periodLabel)
                .font(.custom("Fraunces", size: 18).weight(.medium))
                .foregroundStyle(Color(hex: "#1C3A2B"))

            Text(summary.narrative)
                .font(.custom("Fraunces", size: 17).italic())
                .foregroundStyle(Color(hex: "#1C3A2B"))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                statPill(summary.tripCountLabel)
                statPill(summary.avgComfortLabel)
                statPill(summary.shadedPctLabel)
            }
        }
        .padding(18)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(hex: "#D8E8D8"), lineWidth: 0.5))
    }

    private func statPill(_ text: String) -> some View {
        Text(text)
            .font(.custom("Plus Jakarta Sans", size: 12).weight(.medium))
            .foregroundStyle(Color(hex: "#0F6E56"))
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(hex: "#EAF3DE"), in: Capsule())
    }
}

#Preview {
    JourneySummaryCard(summary: JourneyHistoryMockData.summary)
        .padding()
        .background(Color(hex: "#F0F5F0"))
}
