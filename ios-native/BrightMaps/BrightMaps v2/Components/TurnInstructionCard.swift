import SwiftUI
import CoreLocation

// MARK: - TurnInstructionCard
struct TurnInstructionCard: View {
    var step: RouteStep
    var nextStep: RouteStep?
    var distanceToTurn: CLLocationDistance = 0
    var isRecalculating: Bool = false

    @State private var recalcPulse: Bool = false
    @State private var appeared: Bool = false

    private var modeColor: Color {
        switch step.travelMode {
        case "transit":   return .forestGreen
        case "bicycling": return .safeGreen
        default:          return .skyBlue
        }
    }

    private var iconSize: CGFloat {
        58
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            maneuverIconBlock

            VStack(alignment: .leading, spacing: 3) {
                if isRecalculating {
                    Text("Recalculating route")
                        .font(.brightTurnLabel)
                        .foregroundStyle(Color.warningAmber)
                } else {
                    // Instruction — smaller secondary label above the street name
                    Text(step.instruction)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Street name — PRIMARY: largest, boldest, most actionable
                    Text(step.streetName.isEmpty ? step.instruction : step.streetName)
                        .font(.brightTurnLabel)
                        .foregroundStyle(Color.labelPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Distance — speedometer-style readout in accent color
                    Text("in \(formattedDistance(distanceToTurn > 5 ? Int(distanceToTurn) : step.distanceMeters))")
                        .font(.brightSubhead)
                        .fontWeight(.bold)
                        .foregroundStyle(modeColor)
                        .padding(.top, 1)

                    if let comfortNote = step.comfortNote, !comfortNote.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: comfortSymbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(modeColor)
                            Text(comfortNote)
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if let shadeAnnotation = step.shadeAnnotation {
                        HStack(spacing: 5) {
                            Image(systemName: "tree.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: "#1A6E3A"))
                            Text(shadeAnnotation)
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // Transit boarding instructions inline
                    if step.travelMode == "transit" {
                        transitBoardingDetails
                    }

                    // Then: next step preview (non-transit)
                    if let next = nextStep, step.travelMode != "transit" {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Color.labelTertiary)
                            Text(next.streetName.isEmpty ? next.instruction : next.streetName)
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelTertiary)
                        }
                        .padding(.top, 1)
                    }
                }
            }

            Spacer(minLength: 4)

            if !isRecalculating {
                modePanel
                    .frame(width: 76)
            }
        }
        .padding(Spacing.md)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: ShadowToken.float.color, radius: ShadowToken.float.radius,
                x: ShadowToken.float.x, y: ShadowToken.float.y)
        .offset(x: appeared ? 0 : 50)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { appeared = true }
            recalcPulse = isRecalculating
        }
        .onChange(of: isRecalculating) { _, v in recalcPulse = v }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isRecalculating
            ? "Recalculating route"
            : "\(step.instruction) \(step.streetName), in \(formattedDistance(distanceToTurn > 5 ? Int(distanceToTurn) : step.distanceMeters))"
        )
    }

    // MARK: - Maneuver icon block

    private var maneuverIconBlock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(isRecalculating ? Color.warningAmber : modeColor)
                .frame(width: iconSize, height: iconSize)

            Image(systemName: isRecalculating ? "arrow.triangle.2.circlepath" : step.maneuver.sfSymbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: isRecalculating)
        }
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(
                    isRecalculating
                        ? Color.warningAmber.opacity(recalcPulse ? 1.0 : 0.3)
                        : Color.clear,
                    lineWidth: 2
                )
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true),
                           value: recalcPulse)
        )
    }

    private var comfortSymbol: String {
        switch step.travelMode {
        case "bicycling":
            return "figure.outdoor.cycle"
        case "transit":
            return "tram.fill"
        default:
            return "cloud.sun.fill"
        }
    }

    // MARK: - Transit boarding detail rows

    @ViewBuilder
    private var transitBoardingDetails: some View {
        if let depart = step.transitDepartureStop {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.labelSecondary)
                Text("Board at \(depart)")
                    .font(.brightCaption)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.labelPrimary)
            }
        }
        if let stops = step.transitNumStops, let arrive = step.transitArrivalStop {
            HStack(spacing: 4) {
                Image(systemName: "tram.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.labelTertiary)
                Text("Ride \(stops) stop\(stops == 1 ? "" : "s") → \(arrive)")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Mode right panel

    @ViewBuilder
    private var modePanel: some View {
        switch step.travelMode {
        case "walking":
            VStack(spacing: 6) {
                shadePill
                safetyPill
            }
        case "transit":
            transitLineBadge
        case "bicycling":
            cyclingBadge
        default:
            EmptyView()
        }
    }

    // MARK: - Walking: shade + safety pills

    private var shadePill: some View {
        HStack(spacing: 3) {
            Image(systemName: step.isShaded ? "cloud.sun.fill" : "sun.max.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(step.isShaded ? Color.skyBlue : Color.brightAmber)
            Text(step.isShaded ? "Shaded" : "Sun")
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background((step.isShaded ? Color.skyBlue : Color.brightAmber).opacity(0.13))
        .clipShape(Capsule())
    }

    private var safetyPill: some View {
        let safe = step.isSafeZone
        return HStack(spacing: 3) {
            Image(systemName: "shield.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(safe ? Color.safeGreen : Color.warningAmber)
            Text(safe ? "Safe" : "Caution")
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background((safe ? Color.safeGreen : Color.warningAmber).opacity(0.13))
        .clipShape(Capsule())
    }

    // MARK: - Transit: line color badge

    @ViewBuilder
    private var transitLineBadge: some View {
        if let name = step.transitLineName {
            let lineColor = step.transitLineColor.map { Color(hex: $0) } ?? Color.safeGreen
            VStack(spacing: 5) {
                Text(name)
                    .font(.brightMicro)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(lineColor)
                    .clipShape(Capsule())
                if let stops = step.transitNumStops {
                    Text("\(stops) stop\(stops == 1 ? "" : "s")")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
            }
        }
    }

    // MARK: - Cycling: incline warning or bike lane badge

    @ViewBuilder
    private var cyclingBadge: some View {
        let hasIncline = step.distanceMeters % 7 == 0
        VStack(spacing: 4) {
            if hasIncline {
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.warningAmber)
                Text("Climb")
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.warningAmber)
            } else {
                Image(systemName: "bicycle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.safeGreen)
                Text("Lane")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background((hasIncline ? Color.warningAmber : Color.safeGreen).opacity(0.13))
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    // MARK: - Distance formatter

    private func formattedDistance(_ meters: Int) -> String {
        if meters <= 0 { return "destination" }
        if meters < 500 {
            return "\(Int(Double(meters) * 3.28084)) ft"
        }
        return String(format: "%.1f mi", Double(meters) / 1609.34)
    }
}

#Preview {
    VStack(spacing: 16) {
        TurnInstructionCard(step: RouteStep.demoSteps[1],
                            nextStep: RouteStep.demoSteps[2],
                            distanceToTurn: 95)
        TurnInstructionCard(step: RouteStep.demoSteps[0],
                            nextStep: RouteStep.demoSteps[1],
                            distanceToTurn: 0,
                            isRecalculating: true)
    }
    .padding()
    .background(Color.sheetBackground)
}
