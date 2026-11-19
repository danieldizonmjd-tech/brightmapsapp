import SwiftUI

struct ADAIndicator: View {
    let isAccessible: Bool
    let dataComplete: Bool

    var body: some View {
        if isAccessible && dataComplete {
            Image(systemName: "figure.roll")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(hex: "#1A6E3A"))
                .frame(width: 24, height: 24)
                .background(Color(hex: "#1A6E3A").opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color(hex: "#1A6E3A").opacity(0.24), lineWidth: 0.5)
                )
                .accessibilityLabel("Accessible route")
        }
    }
}
