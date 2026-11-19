import Charts
import SwiftUI

struct TimeOptimizerChart: View {
    let response: TimeOptimizerResponse
    var onSelect: (TimeSlot) -> Void = { _ in }

    var body: some View {
        Chart(response.slots) { slot in
            BarMark(
                x: .value("Time", slot.departureTimeLabel),
                y: .value("Comfort", slot.forecastComfortScore)
            )
            .foregroundStyle(color(for: slot.forecastComfortScore))
            .cornerRadius(4)

            if slot.isRecommended {
                PointMark(
                    x: .value("Best", slot.departureTimeLabel),
                    y: .value("Comfort", slot.forecastComfortScore + 4)
                )
                .foregroundStyle(Color(hex: "#D4A843"))
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis(.hidden)
        .frame(height: 150)
        .accessibilityLabel(response.recommendedLabel)
    }

    private func color(for score: Int) -> Color {
        switch score {
        case 80...100: return Color(hex: "#0F6E56")
        case 55...79: return Color(hex: "#D4A843")
        default: return Color(hex: "#C0392B")
        }
    }
}

#Preview {
    TimeOptimizerChart(response: TimeOptimizerMockData.response)
        .padding()
}
