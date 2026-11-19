import SwiftUI

struct SavedRoutesView: View {
    @EnvironmentObject var logStore: TripLogStore
    @EnvironmentObject var preferences: UserPreferences
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $selectedTab) {
                    Text("Saved").tag(0)
                    Text("Logbook").tag(1)
                    Text("Locations").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.cardBackground)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.bmBorder).frame(height: 0.5)
                }

                Group {
                    switch selectedTab {
                    case 0: SavedRoutesTab()
                    case 1: TripLogbookView()
                    case 2: SavedLocationsView()
                    default: EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.bmBackground)
            .navigationTitle("My routes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.bmGreen, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
    }
}

struct SavedRoutesTab: View {
    @EnvironmentObject var logStore: TripLogStore

    private var favorites: [SavedRoute] { logStore.savedRoutes.filter(\.isFavorite) }
    private var others: [SavedRoute] { logStore.savedRoutes.filter { !$0.isFavorite } }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10, pinnedViews: .sectionHeaders) {
                if logStore.savedRoutes.isEmpty {
                    EmptyStateView(
                        icon: "map",
                        title: "No saved routes yet",
                        subtitle: "Routes you save during navigation appear here."
                    )
                    .padding(.top, 60)
                } else {
                    if !favorites.isEmpty {
                        Section {
                            ForEach(favorites) { route in
                                SavedRouteCard(route: route)
                                    .padding(.horizontal, 16)
                            }
                        } header: {
                            SectionPill(label: "Favorites")
                        }
                    }

                    if !others.isEmpty {
                        Section {
                            ForEach(others) { route in
                                SavedRouteCard(route: route)
                                    .padding(.horizontal, 16)
                            }
                        } header: {
                            SectionPill(label: "All saved routes")
                        }
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
    }
}
