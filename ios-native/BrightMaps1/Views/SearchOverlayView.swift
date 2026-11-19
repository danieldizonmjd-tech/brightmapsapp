import SwiftUI

// MARK: - SearchOverlayView
// MARK: Google Places Integration
// Replace filtered Place.hardcodedPlaces with calls to BrightMapsAPI.autocomplete(query:)
// Debounce with .debounce(0.3s) or Task cancellation pattern.
// On row tap, call BrightMapsAPI.fetchPlaceDetail(placeId:) and push to placeDetail state.
struct SearchOverlayView: View {
    @EnvironmentObject var appState: AppState
    @FocusState private var isFocused: Bool

    @State private var query: String = ""
    @State private var results: [Place] = []
    @State private var searchTask: Task<Void, Never>? = nil

    private let nearYou = Array(Place.hardcodedPlaces.prefix(4))
    private let beltline = Array(Place.hardcodedPlaces.filter { $0.category == "park" }.prefix(3))

    var body: some View {
        ZStack {
            // Background
            Color.sheetBackground
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                // Search bar row
                HStack(spacing: 10) {
                    Button(action: dismiss) {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.forestGreen)
                            .frame(width: 36, height: 36)
                    }

                    ZStack(alignment: .trailing) {
                        TextField("Search places and addresses", text: $query)
                            .font(.brightBody)
                            .focused($isFocused)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onChange(of: query) { _, newVal in
                                scheduleSearch(query: newVal)
                            }
                            .onSubmit { scheduleSearch(query: query) }

                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                                searchTask?.cancel()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Color.labelTertiary)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                            x: 0, y: 2)

                    Button("Cancel", action: dismiss)
                        .font(.brightCaption)
                        .foregroundStyle(Color.forestGreen)
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial)

                // Content
                if query.isEmpty {
                    emptyStateContent
                } else {
                    queryResultsContent
                }
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isFocused = true
            }
        }
    }

    // MARK: Empty state
    private var emptyStateContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Near You")
                ForEach(Array(nearYou.enumerated()), id: \.element.id) { idx, place in
                    SearchResultRow(place: place, onTap: { select(place) })
                    if idx < nearYou.count - 1 { Divider().padding(.leading, 60) }
                }
                .padding(.bottom, Spacing.sm)

                sectionHeader("Along the BeltLine")
                ForEach(Array(beltline.enumerated()), id: \.element.id) { idx, place in
                    SearchResultRow(place: place, onTap: { select(place) })
                    if idx < beltline.count - 1 { Divider().padding(.leading, 60) }
                }
            }
        }
    }

    // MARK: Results
    private var queryResultsContent: some View {
        ScrollView(showsIndicators: false) {
            if results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 40))
                        .foregroundStyle(Color.labelTertiary)
                    Text("No results for "\(query)"")
                        .font(.brightBody)
                        .foregroundStyle(Color.labelSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { idx, place in
                        SearchResultRow(place: place, query: query, onTap: { select(place) })
                        if idx < results.count - 1 { Divider().padding(.leading, 60) }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.brightMicro)
            .tracking(1.2)
            .foregroundStyle(Color.labelSecondary)
            .padding(.horizontal, Spacing.md)
            .padding(.top, Spacing.md)
            .padding(.bottom, 6)
    }

    private func scheduleSearch(query: String) {
        searchTask?.cancel()
        guard !query.isEmpty else { results = []; return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let r = (try? await BrightMapsAPI.autocomplete(query: query)) ?? []
            await MainActor.run { results = r }
        }
    }

    private func select(_ place: Place) {
        isFocused = false
        appState.addRecentSearch(place)
        appState.selectedDestination = place

        Task {
            await appState.fetchRoutes(
                from: appState.cameraPosition.toCoordinate,
                to: place.coordinate
            )
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            dismiss()
        }
    }

    private func dismiss() {
        isFocused = false
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            appState.screenState = .home
        }
    }
}

// MARK: - CameraPosition helper
extension CameraPosition {
    var toCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

#Preview {
    SearchOverlayView()
        .environmentObject(AppState())
}
