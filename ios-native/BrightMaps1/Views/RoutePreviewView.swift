import SwiftUI
import CoreLocation

// MARK: - RoutePreviewView
struct RoutePreviewView: View {
    @EnvironmentObject var appState: AppState

    @State private var isStartingNav = false

    private var destination: Place { appState.selectedDestination ?? Place.hardcodedPlaces[0] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Destination header
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: destination.category, size: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(destination.name)
                        .font(.brightHeadline)
                        .foregroundStyle(Color.labelPrimary)

                    HStack(spacing: 6) {
                        Text(destination.category.capitalized)
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)

                        Text("·")
                            .foregroundStyle(Color.labelTertiary)

                        Text(String(format: "%.1f mi away", destination.distance))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }

                Spacer()

                // Walk time
                HStack(spacing: 4) {
                    walkingFigure
                    Text("~\(appState.selectedRoute?.durationMinutes ?? 22) min")
                        .font(.brightTitle)
                        .foregroundStyle(Color.forestGreen)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.md)

            // Environment summary badges
            HStack(spacing: 8) {
                let cond = appState.environmentConditions
                EnvironmentBadge(type: .shade, value: "\(cond.shadePercent)%", label: "Shade")
                EnvironmentBadge(type: .aqi,   value: cond.aqiLabel,           label: "Air")
                EnvironmentBadge(type: .noise, value: cond.noiseLevel,         label: "Noise")
                Spacer()
            }
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, Spacing.md)

            Divider()

            // Route section header
            Text("Choose Your Route".uppercased())
                .font(.brightMicro)
                .tracking(1.2)
                .foregroundStyle(Color.labelSecondary)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 10)

            // Route option cards
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(appState.availableRoutes) { route in
                        RouteOptionCard(
                            route: route,
                            isSelected: .init(
                                get: { appState.selectedRoute?.id == route.id },
                                set: { _ in appState.selectRoute(route) }
                            ),
                            onSelect: { appState.selectRoute(route) }
                        )
                        .padding(.horizontal, Spacing.md)
                    }
                }
                .padding(.bottom, Spacing.sm)
            }

            Divider()

            // Action buttons
            VStack(spacing: 10) {
                // Start Navigation button
                Button {
                    withAnimation { isStartingNav = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        await MainActor.run {
                            isStartingNav = false
                            appState.startNavigation()
                        }
                    }
                } label: {
                    ZStack {
                        if isStartingNav {
                            ProgressView()
                                .tint(.white)
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("Start Navigation")
                                    .font(.brightSubhead)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(
                        LinearGradient(
                            colors: [.forestGreen, .sageGreen],
                            startPoint: .init(x: 0.2, y: 0),
                            endPoint: .init(x: 0.8, y: 1)
                        )
                    )
                    .clipShape(Capsule())
                    .shadow(color: Color.forestGreen.opacity(0.35), radius: 12, x: 0, y: 6)
                    .scaleEffect(isStartingNav ? 0.97 : 1.0)
                }
                .disabled(isStartingNav)
                .animation(.spring(response: 0.3), value: isStartingNav)

                // Save destination
                Button {
                    if let dest = appState.selectedDestination {
                        appState.saveDestination(dest)
                    }
                } label: {
                    Text("Save Destination")
                        .font(.brightCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.brightAmber)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.md)
        }
        .onAppear {
            fitRouteCamera()
        }
    }

    private var walkingFigure: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            // Head
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 4, y: 0, width: 8, height: 8)), with: .color(.forestGreen))
            // Body
            var body = Path()
            body.move(to: .init(x: cx, y: 8))
            body.addLine(to: .init(x: cx + 3, y: 14))
            body.addLine(to: .init(x: cx - 3, y: 20))
            ctx.stroke(body, with: .color(.forestGreen), lineWidth: 1.5)
        }
        .frame(width: 20, height: 20)
    }

    private func fitRouteCamera() {
        guard let route = appState.selectedRoute, !route.polylineCoords.isEmpty else { return }
        let lats = route.polylineCoords.map { $0.latitude }
        let lngs = route.polylineCoords.map { $0.longitude }
        let centerLat = (lats.min()! + lats.max()!) / 2
        let centerLng = (lngs.min()! + lngs.max()!) / 2
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            appState.cameraPosition = CameraPosition(
                latitude: centerLat, longitude: centerLng,
                zoom: 14, bearing: 0, viewingAngle: 0
            )
        }
    }
}

#Preview {
    let state = AppState()
    state.availableRoutes = Route.sampleRoutes
    state.selectedRoute = Route.sampleRoutes.first
    state.selectedDestination = Place.hardcodedPlaces[1]
    return RoutePreviewView()
        .environmentObject(state)
        .background(Color.sheetBackground)
}
