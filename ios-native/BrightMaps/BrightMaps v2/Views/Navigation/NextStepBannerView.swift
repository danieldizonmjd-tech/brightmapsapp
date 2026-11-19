import SwiftUI

struct NextStepBannerView: View {
    @ObservedObject var navState: LiveNavState
    private let brightMapsGreen = Color(hex: "#1A6E3A")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(distanceString)
                    .font(.hudSecondary)
                    .foregroundStyle(brightMapsGreen)
                    .tracking(0.5)
                    .textCase(.uppercase)
                    .contentTransition(.numericText())
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(brightMapsGreen.opacity(0.12))
                            .frame(height: 3)
                        Capsule()
                            .fill(brightMapsGreen.opacity(0.90))
                            .frame(width: geo.size.width * distanceProgressRatio, height: 3)
                            .animation(.linear(duration: 0.5), value: distanceProgressRatio)
                    }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(maneuverBgColor)
                        .frame(width: 52, height: 52)
                    maneuverGlyph
                        .frame(width: 28, height: 28)
                }
                .shadow(color: maneuverBgColor.opacity(0.40), radius: 6, x: 0, y: 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(compactInstruction(navState.nextStepInstruction))
                        .font(.hudPrimary)
                        .foregroundStyle(brightMapsGreen)
                        .brightTwoLineFit(minimumScale: BrightTextScale.compact)

                    if !navState.afterNextStepInstruction.isEmpty {
                        HStack(spacing: 6) {
                            Text("then")
                                .font(.label)
                                .foregroundStyle(brightMapsGreen)
                                .textCase(.uppercase)
                                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                            Text(thenInstructionText)
                                .font(.hudSecondary)
                                .foregroundStyle(brightMapsGreen.opacity(0.86))
                                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color.white.opacity(0.13))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(brightMapsGreen.opacity(0.18), lineWidth: 0.5)
                                )
                        )
                        .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, navState.laneGuidance != nil ? 9 : 12)

            if let guidance = navState.laneGuidance, !guidance.lanes.isEmpty {
                Divider()
                    .overlay(brightMapsGreen.opacity(0.10))

                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(Array(guidance.lanes.enumerated()), id: \.offset) { _, lane in
                            LaneIndicatorView(lane: lane)
                        }
                    }

                    Spacer(minLength: 8)

                    Text(guidance.instructionText)
                        .font(.brightTiny.weight(.bold))
                        .foregroundStyle(brightMapsGreen.opacity(0.62))
                        .brightSingleLineFit(minimumScale: BrightTextScale.compact)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.warmIvory.opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(brightMapsGreen.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(brightMapsGreen.opacity(0.18), lineWidth: 1)
                )
        )
        .shadow(color: Color.canopyGreen.opacity(0.18), radius: 14, x: 0, y: 5)
    }

    private var distanceString: String {
        let distance = navState.nextStepDistanceMiles
        if distance < 0.02 { return "now" }
        if distance < 0.1 { return "\(max(0, Int((distance * 5280).rounded()))) ft" }
        return String(format: "%.1f mi", distance)
    }

    private var thenInstructionText: String {
        let distance = navState.afterNextStepDistanceMiles
        let distanceText: String
        if distance <= 0 {
            distanceText = ""
        } else if distance < 0.1 {
            distanceText = "\(max(0, Int((distance * 5280).rounded()))) ft "
        } else {
            distanceText = String(format: "%.1f mi ", distance)
        }
        return distanceText + compactInstruction(navState.afterNextStepInstruction)
    }

    private var distanceProgressRatio: Double {
        let triggerMiles = 0.5
        let distance = navState.nextStepDistanceMiles
        guard distance < triggerMiles else { return 0 }
        return max(0, min(1, 1.0 - (distance / triggerMiles)))
    }

    private func compactInstruction(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacements = [
            ("Turn right onto ", "Right on "),
            ("Turn left onto ", "Left on "),
            ("Turn right on ", "Right on "),
            ("Turn left on ", "Left on "),
            ("Slight right onto ", "Slight right "),
            ("Slight left onto ", "Slight left "),
            ("Slight right on ", "Slight right "),
            ("Slight left on ", "Slight left "),
            ("Continue onto ", "Continue "),
            ("Continue on ", "Continue "),
            ("Keep right onto ", "Keep right "),
            ("Keep left onto ", "Keep left "),
            ("Keep right on ", "Keep right "),
            ("Keep left on ", "Keep left "),
            ("Head toward ", "Toward "),
            ("Head ", "")
        ]

        for (prefix, replacement) in replacements
        where text.lowercased().hasPrefix(prefix.lowercased()) {
            text = replacement + String(text.dropFirst(prefix.count))
            break
        }

        return text
            .replacingOccurrences(of: " Avenue", with: " Ave")
            .replacingOccurrences(of: " Street", with: " St")
            .replacingOccurrences(of: " Boulevard", with: " Blvd")
            .replacingOccurrences(of: " Road", with: " Rd")
            .replacingOccurrences(of: " Drive", with: " Dr")
            .replacingOccurrences(of: " Trail", with: " Trl")
    }

    private var maneuverSFSymbol: String {
        switch navState.nextStepManeuverType {
        case .turnRight: return "arrow.turn.up.right"
        case .turnLeft: return "arrow.turn.up.left"
        case .slightRight: return "arrow.up.right"
        case .slightLeft: return "arrow.up.left"
        case .sharpRight: return "arrow.turn.right.down"
        case .sharpLeft: return "arrow.turn.left.down"
        case .uTurn: return "arrow.uturn.left"
        case .arrive: return "flag.checkered"
        case .depart: return "figure.walk"
        case .roundabout: return "arrow.clockwise.circle"
        case .straight: return "arrow.up"
        }
    }

    @ViewBuilder
    private var maneuverGlyph: some View {
        switch navState.nextStepManeuverType {
        case .turnRight:
            CornerTurnArrowView(direction: .right)
        case .turnLeft:
            CornerTurnArrowView(direction: .left)
        default:
            Image(systemName: maneuverSFSymbol)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.warmIvory)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private var maneuverBgColor: Color {
        switch navState.nextStepManeuverType {
        case .arrive: return Color.electricGreen.opacity(0.25)
        case .uTurn: return Color(hex: "#7A2A2A")
        default:
            switch navState.nextStepRoadType {
            case .highway: return Color.aquaBlue.opacity(0.24)
            case .arterial: return Color.electricGreen.opacity(0.20)
            case .street: return Color.electricGreen.opacity(0.18)
            case .path: return Color.lightGreen.opacity(0.24)
            }
        }
    }
}

private enum CornerTurnDirection {
    case left
    case right
}

private struct CornerTurnArrowView: View {
    let direction: CornerTurnDirection

    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let stemX = width * 0.50
            let cornerY = height * 0.34
            let tipX = width * 0.88
            let tipY = cornerY
            let startY = height * 0.94
            let lineWidth: CGFloat = max(3.5, width * 0.13)

            var turnPath = Path()
            turnPath.move(to: CGPoint(x: stemX, y: startY))
            turnPath.addLine(to: CGPoint(x: stemX, y: cornerY))
            turnPath.addLine(to: CGPoint(x: tipX, y: tipY))
            context.stroke(
                turnPath,
                with: .color(Color.warmIvory),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )

            var arrowHead = Path()
            arrowHead.move(to: CGPoint(x: tipX, y: tipY))
            arrowHead.addLine(to: CGPoint(x: width * 0.68, y: height * 0.17))
            arrowHead.move(to: CGPoint(x: tipX, y: tipY))
            arrowHead.addLine(to: CGPoint(x: width * 0.68, y: height * 0.51))
            context.stroke(
                arrowHead,
                with: .color(Color.warmIvory),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
        .scaleEffect(x: direction == .left ? -1 : 1, y: 1)
        .accessibilityHidden(true)
    }
}

struct LaneIndicatorView: View {
    let lane: LaneGuidance.Lane

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(lane.isRecommended ? Color(hex: "#3DD68C").opacity(0.18) : Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(lane.isRecommended ? Color.electricGreen.opacity(0.70) : Color.warmIvory.opacity(0.18), lineWidth: 0.5)
                )
                .frame(width: 18, height: 24)

            Image(systemName: primaryArrow(for: lane.directions))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(lane.isRecommended ? Color.electricGreen : Color.warmIvory.opacity(0.35))
        }
    }

    private func primaryArrow(for directions: [LaneGuidance.LaneDirection]) -> String {
        guard let first = directions.first else { return "arrow.up" }
        switch first {
        case .straight: return "arrow.up"
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .slightLeft: return "arrow.up.left"
        case .slightRight: return "arrow.up.right"
        case .uTurn: return "arrow.uturn.left"
        }
    }
}

#Preview("Next Step Banner") {
    NextStepBannerView(navState: .preview)
        .padding()
        .background(Color(hex: "#0f1a12"))
}
