import SwiftUI

// MARK: - ActiveNavigationView
struct ActiveNavigationView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @StateObject private var simulator = NavigationSimulator()

    @State private var showEndConfirm = false
    @State private var stepProgress: Double = 1.0
    @State private var lastRecenterCheck = Date()
    @State private var stepKey: UUID = UUID()

    private var currentStep: RouteStep? {
        guard !appState.activeRouteSteps.isEmpty,
              appState.currentStepIndex < appState.activeRouteSteps.count else { return nil }
        return appState.activeRouteSteps[appState.currentStepIndex]
    }

    private var stepsRemaining: Int {
        max(0, appState.activeRouteSteps.count - appState.currentStepIndex - 1)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Turn instruction card
            if let step = currentStep {
                TurnInstructionCard(
                    step: step,
                    progressFraction: stepProgress,
                    isRecalculating: false
                )
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.sm)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    )
                )
                .id(step.id)
            }

            // Environment pill — top right, below turn card
            VStack {
                HStack {
                    Spacer()
                    compactEnvironmentPill
                        .padding(.top, 100)
                        .padding(.trailing, Spacing.md)
                }
                Spacer()
            }

            // Bottom bar
            VStack {
                Spacer()
                bottomNavigationBar
            }
        }
        .animation(.easeInOut(duration: 0.25), value: appState.currentStepIndex)
        .onAppear { startSimulation() }
        .onDisappear { simulator.stop() }
        .onChange(of: simulator.currentStepIndex) { _, idx in
            appState.currentStepIndex = idx
            withAnimation { stepProgress = 1.0 }
            animateProgressDown()
        }
        .onChange(of: simulator.isArrived) { _, arrived in
            if arrived {
                withAnimation { appState.activeSheet = .arrival }
            }
        }
        .onChange(of: locationManager.heading) { _, heading in
            guard let heading else { return }
            let now = Date()
            if now.timeIntervalSince(lastRecenterCheck) > 3 {
                lastRecenterCheck = now
                recenterCamera(bearing: heading.trueHeading)
            }
        }
        .confirmationDialog("End navigation?", isPresented: $showEndConfirm, titleVisibility: .visible) {
            Button("End Navigation", role: .destructive) {
                simulator.stop()
                appState.endNavigation()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Environment pill
    private var compactEnvironmentPill: some View {
        let cond = appState.environmentConditions
        return HStack(spacing: 6) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.sageGreen)
            Text("\(cond.shadePercent)% shade · AQI \(cond.aqi)")
                .font(.brightMicro)
                .foregroundStyle(Color.labelSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .shadow(color: ShadowToken.card.color, radius: 6, x: 0, y: 2)
    }

    // MARK: Bottom bar
    private var bottomNavigationBar: some View {
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text(appState.selectedDestination?.name ?? "Destination")
                    .font(.brightSubhead)
                    .foregroundStyle(Color.labelPrimary)

                HStack(spacing: 8) {
                    if let route = appState.selectedRoute {
                        Label("\(route.durationMinutes) min", systemImage: "clock")
                        Label(String(format: "%.1f mi", route.distanceMiles), systemImage: "figure.walk")
                    }
                    Text("\(stepsRemaining) steps left")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)
            }

            Spacer()

            Button {
                showEndConfirm = true
            } label: {
                Text("End")
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Color.dangerRed)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.md)
        .background(.ultraThinMaterial)
        .background(Color.sheetBackground.opacity(0.9))
        .clipShape(
            UnevenRoundedRectangle(
                cornerRadii: .init(topLeading: Radius.lg, bottomLeading: 0,
                                   bottomTrailing: 0, topTrailing: Radius.lg),
                style: .continuous
            )
        )
        .shadow(color: ShadowToken.sheet.color, radius: ShadowToken.sheet.radius,
                x: ShadowToken.sheet.x, y: ShadowToken.sheet.y)
    }

    // MARK: Helpers
    private func startSimulation() {
        locationManager.isNavigating = true
        locationManager.startUpdatingLocation()
        simulator.start(steps: appState.activeRouteSteps)
        animateProgressDown()
        updateCamera()
    }

    private func animateProgressDown() {
        stepProgress = 1.0
        withAnimation(.linear(duration: 4.0)) {
            stepProgress = 0.0
        }
    }

    private func recenterCamera(bearing: Double) {
        guard let loc = locationManager.userLocation else { return }
        withAnimation(.easeInOut(duration: 1.0)) {
            appState.cameraPosition = CameraPosition(
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                zoom: 17,
                bearing: bearing,
                viewingAngle: 45
            )
        }
    }

    private func updateCamera() {
        guard let step = currentStep else { return }
        withAnimation(.easeInOut(duration: 1.5)) {
            appState.cameraPosition = CameraPosition(
                latitude: step.coordinate.latitude,
                longitude: step.coordinate.longitude,
                zoom: 17,
                bearing: locationManager.heading?.trueHeading ?? 0,
                viewingAngle: 45
            )
        }
    }
}

#Preview {
    let state = AppState()
    state.activeRouteSteps = RouteStep.demoSteps
    state.selectedRoute = Route.sampleRoutes[0]
    state.selectedDestination = Place.hardcodedPlaces[1]
    return ZStack {
        Color.sheetBackground.ignoresSafeArea()
        ActiveNavigationView()
            .environmentObject(state)
            .environmentObject(LocationManager())
    }
}
