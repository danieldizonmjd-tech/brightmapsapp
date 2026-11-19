import SwiftUI

struct ComfortReroutingBanner: View {
    let alert: ComfortReroutingAlert
    let onSwitchRoute: () -> Void
    let onKeepGoing: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(hex: "#D4A843"))
                VStack(alignment: .leading, spacing: 3) {
                    Text(alert.alertLabel)
                        .font(.custom("Plus Jakarta Sans", size: 15).weight(.semibold))
                        .foregroundStyle(Color(hex: "#1C3A2B"))
                    Text(alert.detailLabel)
                        .font(.custom("Plus Jakarta Sans", size: 13))
                        .foregroundStyle(Color(hex: "#5A7A5A"))
                }
            }

            HStack {
                Button("Switch route", action: onSwitchRoute)
                    .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(hex: "#0F6E56"), in: Capsule())

                Spacer()

                Button("Keep going", action: onKeepGoing)
                    .font(.custom("Plus Jakarta Sans", size: 13).weight(.semibold))
                    .foregroundStyle(Color(hex: "#BA7517"))
                    .frame(minHeight: 44)
            }
        }
        .padding(16)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(hex: "#D4A843"))
                .frame(height: 1)
        }
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
    }
}

#Preview {
    ComfortReroutingBanner(
        alert: ComfortReroutingAlert(
            triggerLayer: "shade",
            alertLabel: "Sun exposure increases ahead",
            detailLabel: "There may be a shadier way through",
            severity: "moderate",
            newRouteAvailable: false,
            timeCostLabel: nil
        ),
        onSwitchRoute: {},
        onKeepGoing: {}
    )
    .padding()
    .background(Color(hex: "#F0F5F0"))
}
