// Requires opening BrightMaps.xcworkspace (NOT .xcodeproj) so CocoaPods GoogleMaps is linked.
import SwiftUI
import AuthenticationServices
import GoogleMaps

@main
struct BrightMapsApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appState = AppState()
    @StateObject private var locationManager = LocationManager()
    @StateObject private var preferences = UserPreferences.load()
    @StateObject private var logStore = TripLogStore()
    @State private var showLaunchScreen = true

    init() {
        let mapsKey = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String ?? ""
        GMSServices.provideAPIKey(mapsKey)
        BackgroundSessionManager.registerHandlers()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if preferences.hasCompletedOnboarding {
                    HomeView()
                        .environmentObject(appState)
                        .environmentObject(locationManager)
                        .transition(.opacity)
                } else {
                    OnboardingContainerView()
                        .transition(.opacity)
                }

                if showLaunchScreen {
                    BrightMapsLaunchView()
                        .transition(.opacity)
                        .zIndex(100)
                }
            }
            .environmentObject(appState)
            .environmentObject(locationManager)
            .environmentObject(preferences)
            .environmentObject(logStore)
            .animation(.easeInOut(duration: 0.5), value: preferences.hasCompletedOnboarding)
            .animation(.easeOut(duration: 0.35), value: showLaunchScreen)
            .tint(Color.forestGreen)
            .accentColor(Color.forestGreen)
            .onAppear {
                BrightMapsSessionTracker.recordLaunchIfNeeded()
                appState.hasCompletedOnboarding = preferences.hasCompletedOnboarding
                appState.travelMode = preferences.defaultTransportMode.appTravelMode
            }
            .onChange(of: preferences.hasCompletedOnboarding) { _, completed in
                appState.hasCompletedOnboarding = completed
            }
            .onChange(of: preferences.defaultTransportMode) { _, mode in
                appState.travelMode = mode.appTravelMode
                preferences.save()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .background, appState.isNavigating else { return }
                BackgroundSessionManager.scheduleNavigationTask()
                BackgroundSessionManager.scheduleWeatherRefresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .brightMapsDidSignOut)) { _ in
                preferences.clearUserDataForSignOut()
                logStore.clearAllData()
            }
            .onOpenURL { url in
                _ = url
            }
            .task {
                await validateAppleCredentialStateIfNeeded()
                await PurchaseManager.shared.loadProducts()
                await PurchaseManager.shared.updateProStatus(accessToken: appState.sessionToken)
                try? await Task.sleep(nanoseconds: 1_150_000_000)
                showLaunchScreen = false
            }
        }
    }

    private func validateAppleCredentialStateIfNeeded() async {
        let appleUserID = appState.appleUserID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appleUserID.isEmpty else { return }

        let state = await withCheckedContinuation { continuation in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: appleUserID) { state, _ in
                continuation.resume(returning: state)
            }
        }

        switch state {
        case .revoked, .notFound:
            await MainActor.run {
                appState.signOut()
            }
        default:
            break
        }
    }

}

private struct BrightMapsLaunchView: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Color.forestGreen.ignoresSafeArea()

            VStack(spacing: 22) {
                BrightMapsLogoMark(size: 132, glow: false)
                    .scaleEffect(pulse ? 1.03 : 0.98)
                    .shadow(color: .black.opacity(0.22), radius: 24, x: 0, y: 12)

                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.05)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
