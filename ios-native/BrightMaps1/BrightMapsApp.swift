// Requires Google Maps iOS SDK via CocoaPods — see Podfile
// API key loaded from GoogleService-Info.plist — call GMSServices.provideAPIKey("YOUR_API_KEY")
// in application(_:didFinishLaunchingWithOptions:) or in @main init before any map view is shown.
import SwiftUI

@main
struct BrightMapsApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var locationManager = LocationManager()

    init() {
        FontLoader.registerFonts()

        // MARK: Google Maps Initialization
        // Uncomment and replace with your API key when GoogleMaps SDK is installed:
        // #if canImport(GoogleMaps)
        // GMSServices.provideAPIKey("YOUR_GOOGLE_MAPS_API_KEY")
        // #endif
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if appState.hasCompletedOnboarding {
                    HomeView()
                        .environmentObject(appState)
                        .environmentObject(locationManager)
                        .transition(.opacity)
                } else {
                    OnboardingView()
                        .environmentObject(appState)
                        .environmentObject(locationManager)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.5), value: appState.hasCompletedOnboarding)
        }
    }
}
