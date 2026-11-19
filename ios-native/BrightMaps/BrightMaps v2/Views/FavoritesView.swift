import SwiftUI

// MARK: - FavoritesView
struct FavoritesView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var savedPlaces: [SavedFavoritePlace] = []
    @State private var savedRoutes: [SavedFavoriteRoute] = []
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color.sheetBackground, Color(red: 0.04, green: 0.08, blue: 0.16)],
                    startPoint: .top, endPoint: .bottom
                ).ignoresSafeArea()

                VStack(spacing: 0) {
                    Picker("", selection: $selectedTab) {
                        Text("Places").tag(0)
                        Text("Routes").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(Spacing.md)

                    if isLoading {
                        Spacer()
                        ProgressView().tint(Color.safeGreen)
                        Spacer()
                    } else if selectedTab == 0 {
                        savedPlacesTab
                    } else {
                        savedRoutesTab
                    }
                }
            }
            .navigationTitle("My Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.labelTertiary).font(.system(size: 22))
                    }
                }
            }
        }
        .onAppear { loadFavorites() }
    }

    // MARK: - Places Tab
    @ViewBuilder private var savedPlacesTab: some View {
        if savedPlaces.isEmpty {
            emptyState(icon: "mappin.circle.fill", text: "No saved places yet", sub: "Tap ♡ on any place to save it")
        } else {
            List(savedPlaces) { place in
                HStack(spacing: 14) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 22)).foregroundStyle(Color.dangerRed)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.name)
                            .font(.brightCaption).fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        if let addr = place.address {
                            Text(addr).font(.brightMicro).foregroundStyle(Color.labelSecondary)
                        }
                    }
                    Spacer()
                }
                .listRowBackground(Color.sheetBackground.opacity(0.6))
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        Task { try? await BrightMapsAPI.removeFavoritePlace(placeId: place.placeId, token: appState.sessionToken) }
                        savedPlaces.removeAll { $0.id == place.id }
                    } label: {
                        Label("Remove", systemImage: "heart.slash.fill")
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Routes Tab
    @ViewBuilder private var savedRoutesTab: some View {
        if savedRoutes.isEmpty {
            emptyState(icon: "figure.walk.circle.fill", text: "No saved routes yet", sub: "Tap ♡ on a route card to save it")
        } else {
            List(savedRoutes) { route in
                HStack(spacing: 14) {
                    Image(systemName: "figure.walk.circle.fill")
                        .font(.system(size: 22)).foregroundStyle(Color.forestGreen)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(route.name)
                            .font(.brightCaption).fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        HStack(spacing: 8) {
                            if let dur = route.durationMinutes {
                                Text("\(dur) min").font(.brightMicro).foregroundStyle(Color.labelSecondary)
                            }
                            if let dist = route.distanceM {
                                Text(String(format: "%.1f mi", dist / 1609.34))
                                    .font(.brightMicro).foregroundStyle(Color.labelSecondary)
                            }
                            if let shade = route.shadePct {
                                Text("\(Int(shade))% shade")
                                    .font(.brightMicro).foregroundStyle(Color.brightAmber)
                            }
                        }
                    }
                    Spacer()
                }
                .listRowBackground(Color.sheetBackground.opacity(0.6))
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        Task { try? await BrightMapsAPI.removeFavoriteRoute(routeId: route.id, token: appState.sessionToken) }
                        savedRoutes.removeAll { $0.id == route.id }
                    } label: {
                        Label("Remove", systemImage: "heart.slash.fill")
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Empty state
    private func emptyState(icon: String, text: String, sub: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Color.labelTertiary)
            Text(text).font(.brightSubhead).foregroundStyle(Color.labelPrimary)
            Text(sub).font(.brightCaption).foregroundStyle(Color.labelSecondary)
            Spacer()
        }
    }

    private func loadFavorites() {
        guard appState.isSignedIn else { return }
        isLoading = true
        Task {
            async let places = (try? await BrightMapsAPI.getFavoritePlaces(token: appState.sessionToken)) ?? []
            async let routes = (try? await BrightMapsAPI.getFavoriteRoutes(token: appState.sessionToken)) ?? []
            let (p, r) = await (places, routes)
            await MainActor.run {
                savedPlaces = p
                savedRoutes = r
                isLoading = false
            }
        }
    }
}
