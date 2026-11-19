import SwiftUI

struct OnboardingUsageView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @EnvironmentObject var appState: AppState
    @State private var showAccount = false

    private var signedInDisplayName: String {
        let name = appState.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let email = appState.userEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty, !email.localizedCaseInsensitiveContains("@auth.brightmaps.local") { return email }
        return "your account"
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 24)

            VStack(spacing: 8) {
                Text("BrightMaps")
                    .font(.brightTitle)
                    .foregroundStyle(Color.warmIvory)
                Text("Accounts are free and unlock saved routes, places, and history. Pro works without an account, but Apple Health and personalized preferences require one.")
                    .font(.brightBody)
                    .foregroundStyle(Color.warmIvory.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
            }
            .onboardingReveal(0)

            VStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showAccount = true
                } label: {
                    Group {
                        if appState.isSignedIn {
                            Label("Continue as \(signedInDisplayName)", systemImage: "checkmark.circle.fill")
                        } else {
                            Label("Sign in with Apple", systemImage: "apple.logo")
                        }
                    }
                    .font(.buttonPrimary)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(OnboardingPressStyle())
            }
            .padding(.horizontal, 24)
            .onboardingReveal(1)

            Text("Eligible new subscribers can start a 3-day Pro trial. Your local price and renewal terms appear before purchase. Cancel anytime in Apple subscription settings.")
                .font(.brightTiny)
                .foregroundStyle(Color.warmIvory.opacity(0.66))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 26)
                .onboardingReveal(2)

            if !appState.isSignedIn {
                Button("Already have an account? Sign in") {
                    showAccount = true
                }
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.warmIvory)
                .buttonStyle(OnboardingPressStyle())
            }

            Spacer()

            OnboardingNavBar(
                currentStep: 4,
                totalSteps: 7,
                backLabel: "Back",
                continueLabel: appState.isSignedIn ? "Continue" : "Skip for now",
                onBack: { coordinator.goBack() },
                onContinue: { coordinator.advance() }
            )
        }
        .background(ScrapbookBackdrop())
        .sheet(isPresented: $showAccount) {
            AccountView().environmentObject(appState)
        }
    }
}
