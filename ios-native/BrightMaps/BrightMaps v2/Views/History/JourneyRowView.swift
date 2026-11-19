import SwiftUI

struct JourneyRowView: View {
    let journey: JourneyPreview

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: journey.travelModeIcon)
                .foregroundStyle(Color(hex: "#0F6E56"))
                .frame(width: 34, height: 34)
                .background(Color(hex: "#EAF3DE"), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(journey.completedAtLabel)
                    .font(.custom("Plus Jakarta Sans", size: 12).weight(.medium))
                    .foregroundStyle(Color(hex: "#5A7A5A"))
                Text("\(journey.originLabel ?? "Start") → \(journey.destinationLabel)")
                    .font(.custom("Plus Jakarta Sans", size: 14))
                    .foregroundStyle(Color(hex: "#1C3A2B"))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(journey.comfortLabel)
                    .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                    .foregroundStyle(scoreColor)
                Text(journey.durationLabel)
                    .font(.custom("Plus Jakarta Sans", size: 11))
                    .foregroundStyle(Color(hex: "#5A7A5A"))
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "#D8E8D8"), lineWidth: 0.5))
    }

    private var scoreColor: Color {
        switch journey.comfortScore {
        case 80...100: return Color(hex: "#0F6E56")
        case 55...79: return Color(hex: "#D4A843")
        default: return Color(hex: "#BA7517")
        }
    }
}

#Preview {
    JourneyRowView(journey: JourneyHistoryMockData.preview)
        .padding()
}
