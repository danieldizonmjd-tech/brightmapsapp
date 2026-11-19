import SwiftUI
import CoreLocation

// MARK: - OriginPickerSheet
struct OriginPickerSheet: View {
    var onSelect: (Place) -> Void
    var onUseCurrentLocation: () -> Void

    @EnvironmentObject var appState: AppState
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var activeSearchID = UUID()
    @Environment(\.dismiss) private var dismiss
    private let resultMemory = SearchResultMemory.shared

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Use current location button
                Button {
                    onUseCurrentLocation()
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "location.fill")
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 32)
                        Text("Use Current Location")
                            .font(.brightBody)
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.plain)

                Divider()

                // Search field
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.labelTertiary)
                    TextField("Search for a starting point", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .onChange(of: query) { _, newVal in
                            searchPlaces(newVal)
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.labelTertiary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color(UIColor.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                // Results
                if isSearching {
                    ProgressView().padding(.top, 20)
                    Spacer()
                } else {
                    List(results) { place in
                        Button {
                            selectPlace(place)
                        } label: {
                            HStack(spacing: 12) {
                                PlaceCategoryIcon(category: place.category, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name).font(.brightBody).foregroundStyle(Color.labelPrimary)
                                    Text(place.address).font(.brightCaption).foregroundStyle(Color.labelSecondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Choose Starting Point")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.accentColor)
                }
            }
        }
        .onDisappear { searchTask?.cancel() }
    }

    private func searchPlaces(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        guard trimmed.count >= 3 else {
            activeSearchID = UUID()
            results = []
            isSearching = false
            return
        }
        let near = appState.cameraPosition.coordinate
        let cacheKey = originSearchCacheKey(query: trimmed, near: near)
        if let cached = resultMemory.places(for: cacheKey) {
            results = cached
            isSearching = false
            return
        }
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let found = await resolveOriginSearch(query: trimmed, near: near)
            await MainActor.run {
                guard !Task.isCancelled,
                      activeSearchID == searchID,
                      trimmed == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                resultMemory.store(found, for: cacheKey)
                results = found
                isSearching = false
            }
        }
    }

    private func resolveOriginSearch(query: String, near: CLLocationCoordinate2D?) async -> [Place] {
        (try? await BrightMapsAPI.autocomplete(query: query, near: near)) ?? []
    }

    private func selectPlace(_ place: Place) {
        Task {
            var resolved = place
            if place.coordinate.latitude == 0 && place.coordinate.longitude == 0,
               let placeId = place.placeId, !placeId.isEmpty {
                resolved = (try? await BrightMapsAPI.fetchPlaceDetail(
                    placeId: placeId,
                    near: appState.cameraPosition.coordinate
                )) ?? place
            }
            await MainActor.run {
                onSelect(resolved)
                dismiss()
            }
        }
    }

    private func originSearchCacheKey(query: String, near location: CLLocationCoordinate2D?) -> String {
        let normalized = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let location else { return "origin|\(normalized)|none" }
        let lat = (location.latitude * 100).rounded() / 100
        let lng = (location.longitude * 100).rounded() / 100
        return "origin|\(normalized)|\(lat),\(lng)"
    }
}

// MARK: - WaypointPickerSheet
struct WaypointPickerSheet: View {
    var onSelect: (Place) -> Void

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("Search for a stop", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .onChange(of: query) { _, newVal in searchPlaces(newVal) }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.labelTertiary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color(UIColor.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if isSearching {
                    ProgressView().padding(.top, 20)
                    Spacer()
                } else {
                    List(results) { place in
                        Button {
                            onSelect(place)
                        } label: {
                            HStack(spacing: 12) {
                                PlaceCategoryIcon(category: place.category, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name).font(.brightBody).foregroundStyle(Color.labelPrimary)
                                    Text(place.address).font(.brightCaption).foregroundStyle(Color.labelSecondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Add a Stop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Color.accentColor)
                }
            }
        }
    }

    private func searchPlaces(_ q: String) {
        searchTask?.cancel()
        guard q.count >= 2 else { results = []; isSearching = false; return }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms debounce
            guard !Task.isCancelled else { return }
            let found = (try? await BrightMapsAPI.searchPlaces(query: q, near: nil)) ?? []
            await MainActor.run {
                guard !Task.isCancelled else { return }
                results = found
                isSearching = false
            }
        }
    }
}
