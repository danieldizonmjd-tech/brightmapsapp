import SwiftUI

struct LegTimelineRow: View {
    let leg: TransitLeg
    let showsIntermediateStops: Bool
    @State private var isExpanded = false

    private var accentColor: Color {
        if leg.legType == "transit", let color = leg.transitDetail?.lineColor {
            return Color(hex: color)
        }
        return leg.legType == "bike" ? Color(hex: "#D4A843") : Color(hex: "#0F6E56")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(accentColor)
                    .frame(width: 4)

                VStack(alignment: .leading, spacing: 8) {
                    header
                    expandableContent
                }
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.bmBorder, lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var header: some View {
        if let detail = leg.transitDetail {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: detail.vehicleIconLabel.transitTimelineSymbol)
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(accentColor)
                    Text("\(detail.lineName) toward \(detail.headsign.isEmpty ? detail.arrivalStopName : detail.headsign)")
                        .font(.custom("Fraunces", size: 17).weight(.semibold))
                        .foregroundStyle(Color.bmText)
                }
                Text("Departs \(detail.departureTimeLabel) from \(detail.departureStopName)")
                    .font(.brightCaption)
                    .foregroundStyle(Color.bmTextSecond)
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Text(detail.stopCountLabel)
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(Color(hex: "#BA7517"))
                }
                .buttonStyle(.plain)
                Text("Arrives \(detail.arrivalTimeLabel) at \(detail.arrivalStopName)")
                    .font(.brightCaption)
                    .foregroundStyle(Color.bmTextSecond)
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(leg.legType == "bike" ? "Bike · \(leg.durationLabel)" : "Walk · \(leg.durationLabel)")
                    .font(.custom("Fraunces", size: 17).weight(.semibold))
                    .foregroundStyle(Color.bmText)
                if let comfort = leg.comfortLabel {
                    Text(comfort)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.bmTextSecond)
                }
                if leg.navigationSteps?.isEmpty == false {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        Text(isExpanded ? "Hide steps" : "Show steps")
                            .font(.brightCaption.weight(.black))
                            .foregroundStyle(Color(hex: "#0F6E56"))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var expandableContent: some View {
        if isExpanded {
            if let detail = leg.transitDetail {
                if showsIntermediateStops && !detail.intermediateStops.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(detail.intermediateStops, id: \.self) { stop in
                            Text(stop)
                                .font(.brightSmall)
                                .foregroundStyle(Color.bmTextSecond)
                        }
                    }
                    .padding(.top, 2)
                } else if !showsIntermediateStops {
                    FeatureTeaser(
                        featureName: "See every stop",
                        reason: "Expanded transit stop lists are part of BrightMaps Pro",
                        onUpgradeTap: { PaywallCoordinator.shared.present() }
                    )
                }
            } else if let steps = leg.navigationSteps {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(steps) { step in
                        Text("\(step.instruction) · \(step.distanceLabel)")
                            .font(.brightSmall)
                            .foregroundStyle(Color.bmTextSecond)
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

private extension String {
    var transitTimelineSymbol: String {
        switch lowercased() {
        case "bus": return "bus.fill"
        case "train": return "train.side.front.car"
        case "ferry": return "ferry.fill"
        case "cablecar": return "cablecar"
        default: return "tram.fill"
        }
    }
}

#Preview {
    VStack {
        LegTimelineRow(leg: TransitMockData.oneTransfer.legs[0], showsIntermediateStops: true)
        LegTimelineRow(leg: TransitMockData.oneTransfer.legs[1], showsIntermediateStops: true)
    }
    .padding()
    .background(Color.bmBackground)
}
