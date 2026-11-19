import SwiftUI

struct OnboardingWelcomeView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @AppStorage("hasAcceptedLegal") private var hasAcceptedLegal = false

    var body: some View {
        ZStack {
            ScrapbookBackdrop()
            VStack(alignment: .leading, spacing: 28) {
                Spacer(minLength: 30)

                BrightMapsLogoMark(size: 76, glow: true)
                    .padding(.leading, 28)
                    .scrapbookEntrance(0, tiltDegrees: 8)

                VStack(alignment: .leading, spacing: 12) {
                    Text("The better way there.")
                        .font(.custom("Fraunces", size: 46, relativeTo: .largeTitle).weight(.bold))
                        .foregroundStyle(Color.warmIvory)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Walk cooler. More comfortable. Smarter.")
                        .font(.brightBody)
                        .foregroundStyle(Color.warmIvory.opacity(0.78))
                        .padding(.top, 6)
                }
                .padding(.horizontal, 28)
                .onboardingReveal(1)

                Spacer()

                OnboardingProgressDots(current: 0, total: 7)
                    .frame(maxWidth: .infinity, alignment: .center)

                legalConsentRow
                    .padding(.horizontal, 24)
                    .onboardingReveal(2)

                Button {
                    guard hasAcceptedLegal else { return }
                    coordinator.advance()
                } label: {
                    Text("Get Started")
                        .font(.buttonPrimary)
                        .foregroundStyle(Color.brightMapsForest)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(hasAcceptedLegal ? Color.brightMapsAmber : Color.brightMapsAmber.opacity(0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(OnboardingPressStyle())
                .disabled(!hasAcceptedLegal)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .onboardingReveal(3)
            }
        }
    }

    private var legalConsentRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(BrightMapsTheme.Anim.snap) {
                    hasAcceptedLegal.toggle()
                }
            } label: {
                Image(systemName: hasAcceptedLegal ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(hasAcceptedLegal ? Color.brightMapsAmber : Color.warmIvory.opacity(0.7))
                    .scaleEffect(hasAcceptedLegal ? 1.08 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Agree to Terms of Use and Privacy Policy")

            VStack(alignment: .leading, spacing: 1) {
                Text("I agree to BrightMaps'")
                    .foregroundStyle(Color.warmIvory.opacity(0.85))
                HStack(spacing: 4) {
                    Link("Terms of Use", destination: URL(string: "https://brightmaps.app/terms")!)
                        .foregroundStyle(Color.brightMapsAmber)
                    Text("and")
                        .foregroundStyle(Color.warmIvory.opacity(0.85))
                    Link("Privacy Policy", destination: URL(string: "https://brightmaps.app/privacy")!)
                        .foregroundStyle(Color.brightMapsAmber)
                }
            }
            .font(.brightCaption)
            Spacer(minLength: 0)
        }
    }
}
