import SwiftUI
import CoreLocation

struct OnboardingHealthView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @EnvironmentObject var preferences: UserPreferences
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @ObservedObject private var purchaseManager = PurchaseManager.shared

    @State private var logoAppeared = false

    var body: some View {
        ZStack {
            ScrapbookBackdrop()

            VStack(spacing: 24) {
                Spacer(minLength: 24)

                OnboardingProgressDots(current: 6, total: 7)
                    .frame(maxWidth: .infinity, alignment: .center)

                VStack(spacing: 10) {
                    ZStack {
                        OnboardingBreathingRing(diameter: 130, color: .brightMapsAmber)
                        HandDrawnCircle(color: .brightMapsAmber, lineWidth: 3, delay: 0.55)
                            .frame(width: 176, height: 176)
                            .rotationEffect(.degrees(-8))
                        BrightMapsLogoMark(size: 108, glow: true)
                            .scaleEffect(logoAppeared ? 1 : 0.6)
                            .opacity(logoAppeared ? 1 : 0)
                    }
                    .frame(height: 140)
                    .onAppear {
                        withAnimation(.spring(response: 0.6, dampingFraction: 0.62).delay(0.05)) {
                            logoAppeared = true
                        }
                    }

                    Text("You're ready to go")
                        .font(.heroDisplay)
                        .foregroundStyle(Color.warmIvory)
                        .multilineTextAlignment(.center)
                    Text(setupSummary)
                        .font(.brightBody)
                        .foregroundStyle(Color.warmIvory.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .onboardingReveal(0)

                VStack(alignment: .leading, spacing: 14) {
                    statusRow(
                        icon: purchaseManager.isPro ? "sparkles" : "figure.walk",
                        text: purchaseManager.isPro ? "BrightMaps Pro is active" : "Free includes unlimited core route planning"
                    )
                    .onboardingReveal(1)
                    statusRow(
                        icon: appState.isSignedIn ? "checkmark.shield.fill" : "person.crop.circle.badge.plus",
                        text: appState.isSignedIn ? "Your account can save routes, places, and history" : "Create a free account later to save routes, places, and history"
                    )
                    .onboardingReveal(2)
                    statusRow(
                        icon: "heart.fill",
                        text: healthStatusText
                    )
                    .onboardingReveal(3)
                }
                .padding(.horizontal, 30)

                Spacer()

                VStack(spacing: 10) {
                    Button {
                        if let location = locationManager.userLocation {
                            appState.updateUserLocation(location)
                            appState.cameraPosition = CameraPosition(
                                latitude: location.coordinate.latitude,
                                longitude: location.coordinate.longitude,
                                zoom: 16,
                                bearing: 0,
                                viewingAngle: 0
                            )
                        }
                        coordinator.complete(preferences: preferences)
                    } label: {
                        Text("Start exploring")
                            .font(.buttonPrimary)
                            .foregroundStyle(Color.brightMapsForest)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.brightMapsAmber)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(OnboardingPressStyle())

                    Button("Back") {
                        coordinator.goBack()
                    }
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(Color.warmIvory)
                    .buttonStyle(OnboardingPressStyle())
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
                .onboardingReveal(4)
            }
        }
    }

    private var setupSummary: String {
        if purchaseManager.isPro {
            return "Unlimited routing and BrightMaps Pro features are ready."
        }
        return "Core navigation is ready. You can upgrade or create an account later from Settings."
    }

    private var healthStatusText: String {
        if purchaseManager.isPro && appState.isSignedIn {
            return "Connect Apple Health in Settings to power the Heart Rate, Steps, and Calories widgets during navigation"
        }
        return "Apple Health powers optional Heart Rate, Steps, and Calories widgets — requires Pro and an account"
    }

    private func statusRow(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.brightMapsAmber)
                .frame(width: 22)
            Text(text)
                .font(.brightBody.weight(.semibold))
                .foregroundStyle(Color.warmIvory)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }
}

struct HealthFieldRow<Content: View>: View {
    let label: String
    var isLast: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack {
            Text(label)
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.textPrimary)
                .frame(width: 56, alignment: .leading)
            Spacer()
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Color.divider)
                    .frame(height: 0.5)
                    .padding(.leading, 16)
            }
        }
    }
}
