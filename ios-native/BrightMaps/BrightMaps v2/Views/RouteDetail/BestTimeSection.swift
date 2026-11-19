import SwiftUI

struct BestTimeSection: View {
    let response: TimeOptimizerResponse?
    let isLoading: Bool
    var isLocked: Bool = false
    var errorMessage: String? = nil
    var onSelect: (TimeSlot) -> Void = { _ in }

    @State private var isExpanded = false

    private var summaryText: String {
        if let label = response?.recommendedLabel, !label.isEmpty {
            return label.replacingOccurrences(of: "Best time: ", with: "")
        }
        if isLoading { return "Checking" }
        if isLocked { return "BrightMaps Pro" }
        if errorMessage != nil { return "Try again soon" }
        return "Ready when route data arrives"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.28)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.fill")
                        .foregroundStyle(Color(hex: "#D4A843"))
                    Text("Best time to go")
                        .font(.custom("Plus Jakarta Sans", size: 14).weight(.semibold))
                        .foregroundStyle(Color(hex: "#1C3A2B"))
                    Spacer()
                    Text(summaryText)
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(Color(hex: "#5A7A5A"))
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(Color(hex: "#5A7A5A"))
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                if let response {
                    TimeOptimizerChart(response: response, onSelect: onSelect)
                    Text(response.reasoningLabel)
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(Color(hex: "#5A7A5A"))
                } else if isLoading {
                    ProgressView().tint(Color(hex: "#0F6E56"))
                } else if isLocked {
                    FeatureTeaser(
                        featureName: "Plan the easiest departure window",
                        reason: "See how comfort changes throughout the day",
                        onUpgradeTap: { PaywallCoordinator.shared.present() }
                    )
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(hex: "#D4A843"))
                        Text(errorMessage ?? "Best-time planning will appear after this route finishes loading.")
                            .font(.custom("Plus Jakarta Sans", size: 12))
                            .foregroundStyle(Color(hex: "#5A7A5A"))
                    }
                }
            }
        }
        .padding(16)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(hex: "#D8E8D8"), lineWidth: 0.5))
    }
}

#Preview {
    BestTimeSection(response: TimeOptimizerMockData.response, isLoading: false)
        .padding()
        .background(Color(hex: "#F0F5F0"))
}
