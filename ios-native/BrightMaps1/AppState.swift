// Requires Google Maps iOS SDK via CocoaPods — see Podfile
import Foundation
import CoreLocation
import Combine

// MARK: - Camera Position (SDK-independent)
struct CameraPosition: Equatable {
    var latitude: Double
    var longitude: Double
    var zoom: Float
    var bearing: Double
    var viewingAngle: Double

    static let atlanta = CameraPosition(
        latitude: 33.7490, longitude: -84.3880,
        zoom: 14, bearing: 0, viewingAngle: 0
    )
}

// MARK: - Screen State
enum ScreenState: Equatable {
    case home, search, routePreview, activeNavigation, placeDetail, settings, onboarding
}

// MARK: - Active Sheet
enum ActiveSheet: Identifiable {
    case settings, placeDetail, arrival
    var id: Self { self }
}

// MARK: - AppState
@MainActor
final class AppState: ObservableObject {
    @Published var screenState: ScreenState = .home
    @Published var selectedDestination: Place?
    @Published var availableRoutes: [Route] = []
    @Published var selectedRoute: Route?
    @Published var activeRouteSteps: [RouteStep] = []
    @Published var currentStepIndex: Int = 0
    @Published var cameraPosition: CameraPosition = .atlanta
    @Published var environmentConditions: EnvironmentConditions = .placeholder
    @Published var searchQuery: String = ""
    @Published var searchResults: [Place] = []
    @Published var recentSearches: [Place] = []
    @Published var savedPlaces: [SavedPlace] = []
    @Published var mapStyleJSON: String = MapStyle.custom
    @Published var isNavigating: Bool = false
    @Published var activeSheet: ActiveSheet? = nil
    @Published var errorMessage: String? = nil

    @AppStorage("hasCompletedOnboarding") var hasCompletedOnboarding: Bool = false

    // MARK: - Route helpers
    func selectRoute(_ route: Route) {
        selectedRoute = route
        activeRouteSteps = RouteStep.demoSteps
    }

    func startNavigation() {
        guard selectedRoute != nil else { return }
        isNavigating = true
        screenState = .activeNavigation
        currentStepIndex = 0
    }

    func endNavigation() {
        isNavigating = false
        screenState = .home
        selectedRoute = nil
        selectedDestination = nil
        activeRouteSteps = []
        currentStepIndex = 0
        cameraPosition = .atlanta
    }

    func saveDestination(_ place: Place) {
        guard !savedPlaces.contains(where: { $0.place.id == place.id }) else { return }
        savedPlaces.append(SavedPlace(id: UUID(), place: place, savedAt: Date(), note: nil))
    }

    func addRecentSearch(_ place: Place) {
        recentSearches.removeAll { $0.id == place.id }
        recentSearches.insert(place, at: 0)
        if recentSearches.count > 10 { recentSearches = Array(recentSearches.prefix(10)) }
    }

    func showError(_ message: String) {
        errorMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if errorMessage == message { errorMessage = nil }
        }
    }

    // MARK: - Fetch routes (calls API)
    func fetchRoutes(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async {
        do {
            let routes = try await BrightMapsAPI.fetchRoutes(from: origin, to: destination, mode: "walking")
            availableRoutes = routes
            selectedRoute = routes.first(where: { $0.isRecommended }) ?? routes.first
            screenState = .routePreview
        } catch {
            showError("Couldn't load routes. Try again.")
        }
    }
}
