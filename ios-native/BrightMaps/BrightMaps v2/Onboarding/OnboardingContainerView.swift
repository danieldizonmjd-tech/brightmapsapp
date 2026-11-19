import SwiftUI

struct OnboardingContainerView: View {
    @EnvironmentObject var preferences: UserPreferences
    @StateObject private var coordinator = OnboardingCoordinator()

    var body: some View {
        ZStack {
            Color.brightMapsForest.ignoresSafeArea()

            VStack(spacing: 0) {
                Group {
                    switch coordinator.currentStep {
                    case 0: OnboardingWelcomeView()
                    case 1: OnboardingCityCoverageView()
                    case 2: OnboardingShadeMethodologyView()
                    case 3: OnboardingPrioritiesView()
                    case 4: OnboardingUsageView()
                    case 5: OnboardingWidgetsView()
                    case 6: OnboardingHealthView()
                    default: EmptyView()
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.94)),
                    removal: .move(edge: .leading).combined(with: .opacity).combined(with: .scale(scale: 0.96))
                ))
                .id(coordinator.currentStep)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environmentObject(coordinator)
    }
}

struct OnboardingProgressDots: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index <= current ? Color.brightMapsAmber : Color.warmIvory.opacity(0.28))
                    .frame(width: index == current ? 20 : 6, height: 6)
                    .animation(.spring(duration: 0.3), value: current)
            }
        }
    }
}

struct OnboardingNavBar: View {
    let currentStep: Int
    let totalSteps: Int
    let backLabel: String
    let continueLabel: String
    let onBack: () -> Void
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            OnboardingProgressDots(current: currentStep, total: totalSteps)
            HStack(spacing: 12) {
                Button(backLabel, action: onBack)
                    .font(.buttonPrimary)
                    .foregroundStyle(Color.warmIvory)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.warmIvory.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .buttonStyle(OnboardingPressStyle())

                Button(continueLabel, action: onContinue)
                    .font(.buttonPrimary)
                    .foregroundStyle(Color.brightMapsForest)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.brightMapsAmber)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .buttonStyle(OnboardingPressStyle())
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(Color.brightMapsForest)
    }
}
