import SwiftUI

// MARK: - RerouteCardView
/// Bottom-anchored floating card that appears when a better route proposal arrives.

struct RerouteCardView: View {
    let proposal: NavRerouteProposal
    let onAccept: () -> Void
    let onDismiss: () -> Void

    @State private var isAnimating = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {

            // MARK: Header
            HStack(spacing: Spacing.sm) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.forestGreen)
                Text("Better Route Found")
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
                Spacer()
            }

            // MARK: Score comparison
            HStack(spacing: Spacing.md) {
                scoreCircle(score: Int(proposal.originalRemainingScore), isProposed: false)

                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.labelTertiary)

                scoreCircle(score: Int(proposal.proposedScore), isProposed: true)

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text("+\(Int(proposal.scoreDelta)) comfort")
                        .font(.brightCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.safeGreen)
                    if !proposal.timeDeltaFormatted.isEmpty {
                        Text(proposal.timeDeltaFormatted)
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }
            }

            // MARK: Summary
            Text(proposal.summary)
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            // MARK: Buttons
            VStack(spacing: Spacing.sm) {
                Button(action: onAccept) {
                    Text("Accept")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.forestGreen)
                        .clipShape(Capsule())
                }

                Button(action: onDismiss) {
                    Text("Skip")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
            }
        }
        .padding(Spacing.lg)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: ShadowToken.float.color, radius: 20, x: 0, y: 8)
        .scaleEffect(isAnimating ? 1.0 : 0.9)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
                isAnimating = true
            }
        }
    }

    // MARK: - Score circle

    private func scoreCircle(score: Int, isProposed: Bool) -> some View {
        ZStack {
            Circle()
                .fill(
                    isProposed
                        ? Color.safeGreen.opacity(0.15)
                        : Color.labelTertiary.opacity(0.1)
                )
                .frame(width: 52, height: 52)

            VStack(spacing: 0) {
                Text("\(score)")
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                    .foregroundStyle(isProposed ? Color.safeGreen : Color.labelSecondary)
                    .monospacedDigit()
                Text("score")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
    }
}

#Preview {
    let proposal = NavRerouteProposal(
        proposalId: "preview-reroute",
        trigger: "comfort_drop",
        originalRemainingScore: 58,
        proposedScore: 76,
        scoreDelta: 18,
        timeDeltaS: 120,
        summary: "Avoid the sun-exposed block on Spring St — take Peachtree instead."
    )
    return ZStack(alignment: .bottom) {
        Color.sheetBackground.ignoresSafeArea()
        RerouteCardView(proposal: proposal, onAccept: {}, onDismiss: {})
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, 32)
    }
}
