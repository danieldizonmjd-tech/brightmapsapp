import SwiftUI

struct TransitRouteCard: View {
    let route: TransitRoute
    let isSelected: Bool
    let isLocked: Bool
    let canStartNavigation: Bool
    let onSelect: () -> Void
    let onStartNavigation: () -> Void
    let onUnlock: () -> Void

    var body: some View {
        Button(action: onSelect) {
            ZStack {
                cardContent
                    .blur(radius: isLocked ? 4 : 0)
                    .allowsHitTesting(!isLocked)

                if isLocked {
                    lockedOverlay
                }
            }
        }
        .buttonStyle(.plain)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? Color.electricGreen.opacity(0.95) : Color.white.opacity(0.14), lineWidth: isSelected ? 1.4 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: isSelected ? Color.canopyGreen.opacity(0.22) : Color.black.opacity(0.08), radius: isSelected ? 14 : 8, y: 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(route.summaryLabel), \(route.totalDurationLabel), \(route.localArrivalLabel)")
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                modePillStrip
                Spacer(minLength: 8)
                if route.isRecommended {
                    Text("Best option")
                        .font(.custom("Fraunces", size: 11).italic())
                        .foregroundStyle(Color.canopyGreen)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.electricGreen.opacity(0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text(route.totalDurationLabel)
                    .font(.custom("Fraunces", size: 21).italic())
                    .foregroundStyle(Color.white)
                    .minimumScaleFactor(0.72)
                Spacer()
                Text(route.localArrivalLabel.replacingOccurrences(of: "Arrives around", with: "Arrives"))
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .minimumScaleFactor(0.75)
            }

            if let comfortNudge = route.comfortNudge, !comfortNudge.isEmpty {
                Text(comfortNudge)
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(Color.brightAmber.opacity(0.95))
                    .minimumScaleFactor(0.8)
            }

            Divider()
                .overlay(Color.white.opacity(0.14))

            HStack(spacing: 8) {
                Text(route.totalDistanceLabel)
                Text("·")
                Text(transferText)
                Text("·")
                Text(route.firstLastMileMode == "bike" ? "Bike to station" : "Walk to station")
            }
            .font(.brightCaption.weight(.semibold))
            .foregroundStyle(Color.white.opacity(0.76))
            .minimumScaleFactor(0.72)

            Button {
                canStartNavigation ? onStartNavigation() : onSelect()
            } label: {
                Text(canStartNavigation ? "START NAVIGATION" : "VIEW ROUTE")
                    .font(.brightCaption.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(Color.canopyGreen)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.electricGreen, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(canStartNavigation ? "Start transit navigation" : "View transit route")
        }
        .padding(16)
        .background(
            ZStack {
                Color.canopyGreen
                Rectangle().fill(Color.black.opacity(isSelected ? 0.03 : 0.08))
                Circle()
                    .fill(Color.electricGreen.opacity(isSelected ? 0.13 : 0.08))
                    .frame(width: 170, height: 170)
                    .offset(x: 128, y: -72)
            }
        )
    }

    private var modePillStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(route.legs.enumerated()), id: \.element.id) { index, leg in
                    LegPillView(leg: leg, animationDelay: Double(index) * 0.08)
                    if index < route.legs.count - 1 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(Color.white.opacity(0.58))
                    }
                }
            }
        }
    }

    private var lockedOverlay: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 18, weight: .black))
                .foregroundStyle(Color.brightAmber)
            Text("Unlock with Pro")
                .font(.custom("Fraunces", size: 18).weight(.semibold))
                .foregroundStyle(Color.canopyGreen)
            Button("See Pro") { onUnlock() }
                .font(.brightCaption.weight(.black))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.canopyGreen, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }

    private var transferText: String {
        if route.transferCount == 0 { return "Direct" }
        return route.transferCount == 1 ? "1 transfer" : "\(route.transferCount) transfers"
    }
}

#Preview {
    VStack(spacing: 16) {
        TransitRouteCard(
            route: TransitMockData.oneTransfer,
            isSelected: true,
            isLocked: false,
            canStartNavigation: true,
            onSelect: {},
            onStartNavigation: {},
            onUnlock: {}
        )
        TransitRouteCard(
            route: TransitMockData.twoTransfers,
            isSelected: false,
            isLocked: true,
            canStartNavigation: false,
            onSelect: {},
            onStartNavigation: {},
            onUnlock: {}
        )
    }
    .padding()
    .background(Color.bmBackground)
}
