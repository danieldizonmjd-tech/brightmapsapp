import SwiftUI

struct NavigationHUDFreeView: View {
    let state: BrightMapsActivityAttributes.ContentState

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
    }
}

#Preview {
    NavigationHUDFreeView(state: .previewFree)
        .padding()
        .background(Color(hex: "#F0F5F0"))
}
