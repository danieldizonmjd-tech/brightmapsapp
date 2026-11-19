import SwiftUI

struct ProfileStatsSection: View {
    @EnvironmentObject var logStore: TripLogStore

    private var stats: [(label: String, value: String)] {
        let walkedEntries = logStore.meaningfulEntries.filter {
            $0.transportMode == TravelMode.walking.rawValue
        }
        let milesWalked = walkedEntries.reduce(0) { $0 + $1.distanceMiles }
        let averageShade = walkedEntries.isEmpty
            ? 0
            : walkedEntries.map(\.averageShadePercent).reduce(0, +) / Double(walkedEntries.count)
        return [
            ("Total walks", "\(walkedEntries.count)"),
            ("Miles walked", String(format: "%.0f", milesWalked)),
            ("Avg shade", "\(Int(averageShade.rounded()))%"),
            ("Calories", logStore.totalCaloriesFormatted)
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            ProfileSectionHeader(title: "Lifetime stats")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 0) {
                ForEach(Array(stats.enumerated()), id: \.offset) { index, stat in
                    VStack(spacing: 3) {
                        Text(stat.value)
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(Color.bmGreen)
                        Text(stat.label)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.bmTextSecond)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.cardBackground)
                    .overlay(alignment: .trailing) {
                        if index % 2 == 0 {
                            Rectangle().fill(Color.bmBorder).frame(width: 0.5)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if index < 2 {
                            Rectangle().fill(Color.bmBorder).frame(height: 0.5)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 0).strokeBorder(Color.bmBorder, lineWidth: 0.5))
        }
    }
}
