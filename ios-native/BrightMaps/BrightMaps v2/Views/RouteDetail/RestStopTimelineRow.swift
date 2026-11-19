import SwiftUI

struct RestStopTimelineRow: View {
    let stop: RestStopRouteStop

    var body: some View {
        if stop.noStopFound {
            Text(stop.noStopLabel ?? "No restroom found around this point")
                .font(.brightCaption.italic())
                .foregroundStyle(Color.labelSecondary)
                .padding(.leading, 18)
        } else {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hex: "#D4A843"))
                    .frame(width: 4)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "toilet")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(hex: "#BA7517"))
                        Text("Rest Stop — \(stop.name)")
                            .font(.brightCaption.weight(.black))
                            .foregroundStyle(Color(hex: "#1C3A2B"))
                    }

                    Text([stop.targetElapsedLabel, stop.placeTypeLabel, stop.openingHoursLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

#Preview {
    RestStopTimelineRow(stop: .preview)
        .padding()
}

