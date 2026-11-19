import SwiftUI

struct FeatureTeaser: View {

    let featureName: String
    let reason: String
    let onUpgradeTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color.bmGreen)
                .padding(10)
                .background(Color.bmGreenLight)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(featureName)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.bmText)
                Text(reason)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }

            Spacer()

            Button("Pro", action: onUpgradeTap)
                .font(.system(size: 13, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.bmGreen)
                .clipShape(Capsule())
        }
        .padding(12)
        .background(Color.bmCardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.bmBorder, lineWidth: 0.5)
        )
    }
}

struct TrialExpiryBanner: View {

    let onUpgradeTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.badge.xmark")
                .font(.system(size: 18))
                .foregroundStyle(Color.bmAmber)

            VStack(alignment: .leading, spacing: 1) {
                Text("Your free trial has ended")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.bmText)
                Text("Subscribe to keep routing comfortably")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }

            Spacer()

            Button("Upgrade", action: onUpgradeTap)
                .font(.system(size: 13, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.bmGreen)
                .clipShape(Capsule())
        }
        .padding(14)
        .background(Color.bmCardBg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.bmAmber.opacity(0.5), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        .padding(.horizontal, 12)
    }
}

struct TrialStatusBanner: View {

    @State private var isDismissed = false
    private let trial = TrialManager.shared
    let onUpgradeTap: () -> Void

    var body: some View {
        if trial.isTrialActive && !isDismissed {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(Color.bmGreenLight, lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: 1.0 - trial.trialProgressFraction)
                        .stroke(Color.bmGreen, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut, value: trial.trialProgressFraction)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(trial.statusCopy)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.bmText)
                    if trial.daysRemaining <= 2 {
                        Text("Upgrade now to keep your routes")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.bmAmber)
                    }
                }

                Spacer()

                if trial.daysRemaining <= 3 {
                    Button("Upgrade", action: onUpgradeTap)
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.bmGreen)
                        .clipShape(Capsule())
                }

                Button { isDismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.bmTextSecond)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(Color.bmCardBg)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.bmBorder, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
            .padding(.horizontal, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

#Preview("Feature Teaser") {
    FeatureTeaser(
        featureName: "See hours and ratings",
        reason: "Know what is open before you arrive",
        onUpgradeTap: {}
    )
    .padding()
    .background(Color.bmBackground)
}

#Preview("Trial Status Banner") {
    TrialStatusBanner(onUpgradeTap: {})
}
