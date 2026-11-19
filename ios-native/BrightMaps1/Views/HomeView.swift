import SwiftUI

// MARK: - HomeView
struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager

    @State private var showErrorToast = false
    @State private var polylineCoords: [CLLocationCoordinate2D] = []
    @State private var markers: [BrightMarker] = []
    @State private var mapBearing: Double = 0

    var body: some View {
        ZStack {
            // Full-screen map
            BrightMapsMapView(
                cameraPosition: $appState.cameraPosition,
                polylineCoords: $polylineCoords,
                mapStyleJSON: $appState.mapStyleJSON,
                markers: $markers,
                onMapTap: { _ in },
                onMarkerTap: { marker in
                    if let place = Place.hardcodedPlaces.first(where: { $0.name == marker.title }) {
                        appState.selectedDestination = place
                        withAnimation { appState.screenState = .placeDetail }
                    }
                }
            )
            .ignoresSafeArea()

            // Location denied banner
            if locationManager.shouldShowSettingsPrompt {
                VStack {
                    LocationDeniedBanner()
                    Spacer()
                }
                .padding(.top, 60)
            }

            // Top-left: Logo pill
            VStack {
                HStack {
                    logoPill
                    Spacer()
                    // Top-right: map control buttons
                    VStack(spacing: 10) {
                        MapControlButton(
                            systemImage: "location.north.fill",
                            action: { resetCameraNorth() },
                            compassBearing: mapBearing
                        )
                        MapControlButton(
                            systemImage: "location.fill",
                            action: { locateUser() },
                            isLocating: locationManager.userLocation == nil
                        )
                    }
                    .padding(.trailing, Spacing.md)
                }
                .padding(.top, 56)
                .padding(.leading, Spacing.md)

                // Environment conditions strip
                if appState.screenState == .home || appState.screenState == .routePreview {
                    environmentStrip
                        .padding(.top, Spacing.sm)
                }

                Spacer()
            }

            // Bottom sheet
            if appState.screenState != .search && appState.screenState != .activeNavigation {
                GeometryReader { geo in
                    VStack {
                        Spacer()
                        BottomSheetView {
                            sheetContent
                        }
                        .frame(height: geo.size.height)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(.opacity)
            }

            // Active navigation overlay
            if appState.screenState == .activeNavigation {
                ActiveNavigationView()
                    .transition(.opacity)
            }

            // Search overlay
            if appState.screenState == .search {
                SearchOverlayView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }

            // Error toast
            if let error = appState.errorMessage {
                VStack {
                    ErrorToast(message: error)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                }
                .padding(.top, 54)
                .zIndex(20)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: appState.screenState)
        .animation(.easeInOut(duration: 0.3), value: appState.errorMessage)
        .onAppear {
            locationManager.requestLocationPermission()
            Task {
                let cond = try? await BrightMapsAPI.fetchEnvironment(
                    lat: appState.cameraPosition.latitude,
                    lng: appState.cameraPosition.longitude
                )
                if let cond { appState.environmentConditions = cond }
            }
        }
        .onChange(of: locationManager.userLocation) { _, loc in
            updatePolylineAndMarkers()
        }
        .onChange(of: appState.selectedRoute) { _, route in
            polylineCoords = route?.polylineCoords ?? []
        }
        .onChange(of: appState.selectedDestination) { _, dest in
            updateMarkers(for: dest)
        }
        .sheet(item: $appState.activeSheet) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .placeDetail:
                if let place = appState.selectedDestination {
                    PlaceDetailView(place: place)
                        .presentationDetents([.medium, .large])
                }
            case .arrival:
                if let dest = appState.selectedDestination {
                    ArrivalView(destination: dest)
                        .presentationDetents([.medium])
                        .interactiveDismissDisabled()
                }
            }
        }
    }

    // MARK: - Sheet content routing
    @ViewBuilder
    private var sheetContent: some View {
        switch appState.screenState {
        case .home:
            HomeSheetContentView()
        case .routePreview:
            RoutePreviewView()
        case .placeDetail:
            if let place = appState.selectedDestination {
                PlaceDetailView(place: place)
            }
        default:
            HomeSheetContentView()
        }
    }

    // MARK: - Logo pill
    private var logoPill: some View {
        Button {
            appState.activeSheet = .settings
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.forestGreen)
                Text("BrightMaps")
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.cardBackground)
            .clipShape(Capsule())
            .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                    x: ShadowToken.card.x, y: ShadowToken.card.y)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Environment strip
    private var environmentStrip: some View {
        let cond = appState.environmentConditions
        return HStack(spacing: 8) {
            EnvironmentBadge(type: .shade, value: "\(cond.shadePercent)%", label: "Shade")
            EnvironmentBadge(type: .aqi,   value: cond.aqiLabel,           label: "Air")
            EnvironmentBadge(type: .noise, value: cond.noiseLevel,         label: "Noise")
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .shadow(color: ShadowToken.card.color, radius: 8, x: 0, y: 3)
    }

    // MARK: - Helpers
    private func locateUser() {
        guard let loc = locationManager.userLocation else {
            locationManager.startUpdatingLocation()
            return
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            appState.cameraPosition = CameraPosition(
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                zoom: 16,
                bearing: locationManager.heading?.trueHeading ?? 0,
                viewingAngle: 0
            )
        }
    }

    private func resetCameraNorth() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            appState.cameraPosition.bearing = 0
            appState.cameraPosition.viewingAngle = 0
            mapBearing = 0
        }
    }

    private func updatePolylineAndMarkers() {}

    private func updateMarkers(for place: Place?) {
        guard let place else { markers = []; return }
        markers = [
            BrightMarker(
                id: UUID(),
                coordinate: place.coordinate,
                title: place.name,
                category: place.category,
                color: .forestGreen
            )
        ]
    }
}

// MARK: - Location Denied Banner
private struct LocationDeniedBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "location.slash.fill")
                .foregroundStyle(Color.dangerRed)
            Text("Location access denied.")
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
            Spacer()
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Settings")
                    .font(.brightMicro)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.dangerRed)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: ShadowToken.card.color, radius: 10, x: 0, y: 4)
        .padding(.horizontal, Spacing.md)
    }
}

// MARK: - Error Toast
private struct ErrorToast: View {
    var message: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.warningAmber)
            Text(message)
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .clipShape(Capsule())
        .shadow(color: ShadowToken.card.color, radius: 10, x: 0, y: 4)
        .padding(.horizontal, Spacing.xl)
    }
}

#Preview {
    HomeView()
        .environmentObject(AppState())
        .environmentObject(LocationManager())
}
