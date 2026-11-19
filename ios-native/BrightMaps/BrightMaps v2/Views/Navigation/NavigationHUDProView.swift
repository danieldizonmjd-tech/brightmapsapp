import SwiftUI

struct NavigationHUDProView: View {
    let state: BrightMapsActivityAttributes.ContentState
    let onConditionTap: (ConditionDetailKind) -> Void

    var body: some View {
        VStack(spacing: 8) {
            NextTurnIndicator(
                instruction: state.nextInstruction,
                distanceText: state.nextInstructionDistance,
                maneuverSymbol: directionSymbol(for: state.nextInstruction),
                shadeType: state.shadeType,
                currentShadePct: state.currentShadePct
            )
        }
        .overlay(alignment: .top) {
            if state.rerouteAlertActive {
                RerouteAlertBanner(label: state.rerouteAlertLabel, detail: state.rerouteAlertDetail)
                    .padding(.horizontal, 12)
                    .offset(y: -52)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var etaBar: some View {
        HStack(spacing: 10) {
            Text("ETA \(state.etaLabel)")
                .font(.custom("Fraunces", size: 17).weight(.medium))
                .foregroundStyle(Color(hex: "#D4A843"))
            Text("\(state.minutesRemaining) min")
                .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
            Spacer()
            Text(state.distanceRemainingLabel)
                .font(.custom("Plus Jakarta Sans", size: 12))
                .foregroundStyle(Color.labelSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }
}

#Preview("Good") {
    NavigationHUDProView(state: .previewGood, onConditionTap: { _ in })
        .padding()
        .background(Color(hex: "#F0F5F0"))
}

#Preview("Degraded") {
    NavigationHUDProView(state: .previewDegraded, onConditionTap: { _ in })
        .padding()
        .background(Color(hex: "#F0F5F0"))
}
