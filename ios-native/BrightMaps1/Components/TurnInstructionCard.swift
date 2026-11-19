import SwiftUI

// MARK: - TurnInstructionCard
struct TurnInstructionCard: View {
    var step: RouteStep
    var progressFraction: Double  // 0.0–1.0, time remaining on this step
    var isRecalculating: Bool = false

    @State private var recalcPulse: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            // Maneuver icon square
            ZStack {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(isRecalculating ? Color.warningAmber : Color.forestGreen)
                    .frame(width: 52, height: 52)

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

            // Instruction text
            VStack(alignment: .leading, spacing: 3) {
                if isRecalculating {
                    Text("Recalculating")
                        .font(.brightCaption)
                        .foregroundStyle(Color.warningAmber)
                } else {
                    Text(step.instruction)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)

                    Text(step.streetName)
                        .font(.brightTurnLabel)
                        .foregroundStyle(Color.labelPrimary)

                    Text("in \(formattedDistance(step.distanceFeet))")
                        .font(.brightDistance)
                        .foregroundStyle(Color.labelSecondary)
                }
            }

            Spacer()

            // Circular progress ring
            ZStack {
                Circle()
                    .stroke(Color(UIColor.separator), lineWidth: 3)
                    .frame(width: 40, height: 40)

                Circle()
                    .trim(from: 0, to: CGFloat(progressFraction))
                    .stroke(Color.forestGreen, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 40, height: 40)
                    .animation(.linear(duration: 0.5), value: progressFraction)

                Text(remainingMinutesText)
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.forestGreen)
            }
        }
        .padding(Spacing.md)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: ShadowToken.float.color, radius: ShadowToken.float.radius,
                x: ShadowToken.float.x, y: ShadowToken.float.y)
        .onAppear { recalcPulse = isRecalculating }
        .onChange(of: isRecalculating) { _, newVal in recalcPulse = newVal }
    }

    private var remainingMinutesText: String {
        let mins = max(1, Int(progressFraction * 30))
        return "\(mins)m"
    }

    private func formattedDistance(_ feet: Int) -> String {
        feet == 0 ? "destination" : feet > 1000 ? "\(feet / 1000).\((feet % 1000) / 100) mi" : "\(feet) ft"
    }
}

#Preview {
    VStack(spacing: 16) {
        TurnInstructionCard(step: RouteStep.demoSteps[1], progressFraction: 0.6)
        TurnInstructionCard(step: RouteStep.demoSteps[0], progressFraction: 0.2, isRecalculating: true)
    }
    .padding()
    .background(Color.sheetBackground)
}
