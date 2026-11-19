import SwiftUI

struct OnboardingWidgetsView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @EnvironmentObject var locationManager: LocationManager

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 36)

            VStack(spacing: 18) {
                ZStack {
                    OnboardingBreathingRing(diameter: 190, color: .brightMapsAmber)
                    Circle()
                        .fill(Color.warmIvory.opacity(0.10))
                        .frame(width: 150, height: 150)
                    Circle()
                        .stroke(Color.warmIvory.opacity(0.18), lineWidth: 1)
                        .frame(width: 190, height: 190)
                    BrightMapsLogoMark(size: 150, glow: true)
                        .clipShape(Circle())
                }
                .frame(height: 190)
            }
            .onboardingReveal(0)

            VStack(spacing: 10) {
                Text("BrightMaps needs your location")
                    .font(.sectionTitle)
                    .foregroundStyle(Color.warmIvory)
                    .multilineTextAlignment(.center)
                Text("We use it to route from where you are and show real-time comfort along your path. We never sell your location data.")
                    .font(.brightBody)
                    .foregroundStyle(Color.warmIvory.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
            }
            .onboardingReveal(1)

            VStack(spacing: 12) {
                Button {
                    locationManager.requestLocationPermission()
                    coordinator.advance()
                } label: {
                    HStack(spacing: 8) {
                        Text("Continue")
                            .font(.buttonPrimary)
                        Image(systemName: "arrow.right")
                            .font(.brightCaption.weight(.semibold))
                    }
                    .foregroundStyle(Color.brightMapsForest)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.brightMapsAmber)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(OnboardingPressStyle())
            }
            .padding(.horizontal, 24)
            .onboardingReveal(2)

            Spacer()

            OnboardingProgressDots(current: 5, total: 7)
                .padding(.bottom, 24)
        }
        .background(ScrapbookBackdrop())
    }
}
