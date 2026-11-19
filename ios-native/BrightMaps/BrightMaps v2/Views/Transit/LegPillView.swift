import SwiftUI

struct LegPillView: View {
    let leg: TransitLeg
    var animationDelay: Double = 0

    @State private var isVisible = false

    private var fillColor: Color {
        if leg.legType == "transit", let color = leg.transitDetail?.lineColor {
            return Color(hex: color)
        }
        if leg.legType == "bike" {
            return Color(hex: "#D4A843")
        }
        return Color(hex: "#0F6E56")
    }

    private var foregroundColor: Color {
        if leg.legType == "transit", let color = leg.transitDetail?.lineTextColor {
            return Color(hex: color)
        }
        return .white
    }

    private var symbol: String {
        if leg.legType == "bike" { return "bicycle" }
        if leg.legType == "transit" {
            return leg.transitDetail?.vehicleIconLabel.transitPillSymbol ?? "tram.fill"
        }
        return "figure.walk"
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .black))
            Text(leg.legType == "transit" ? transitLabel : leg.durationLabel)
                .font(.brightTiny.weight(.black))
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(fillColor, in: Capsule())
        .opacity(isVisible ? 1 : 0)
        .offset(y: isVisible ? 0 : 6)
        .onAppear {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82).delay(animationDelay)) {
                isVisible = true
            }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var transitLabel: String {
        guard let detail = leg.transitDetail else { return leg.durationLabel }
        let line = detail.lineShortName.isEmpty ? detail.vehicleType : detail.lineShortName
        return "\(line) · \(leg.durationLabel)"
    }

    private var accessibilityText: String {
        if let detail = leg.transitDetail {
            return "\(detail.lineName) \(detail.vehicleType), \(detail.stopCountLabel), \(leg.durationLabel)"
        }
        return "\(leg.durationLabel), \(leg.comfortLabel ?? "comfort details available")"
    }
}

private extension String {
    var transitPillSymbol: String {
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
    HStack {
        LegPillView(leg: TransitMockData.oneTransfer.legs[0])
        LegPillView(leg: TransitMockData.oneTransfer.legs[1], animationDelay: 0.08)
    }
    .padding()
    .background(Color.bmBackground)
}
