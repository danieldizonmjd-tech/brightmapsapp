import SwiftUI
import CoreLocation

struct ProfilePlacesSection: View {
    @EnvironmentObject var preferences: UserPreferences
    @State private var editingPlaceType: PlaceType?

    enum PlaceType: Identifiable {
        case home
        case work
        case school
        case custom(SavedLocation)
        case newCustom

        var id: String {
            switch self {
            case .home: return "home"
            case .work: return "work"
            case .school: return "school"
            case .custom(let location): return "custom-\(location.id.uuidString)"
            case .newCustom: return "new-custom"
            }
        }

        var defaultName: String {
            switch self {
            case .home: return "Home"
            case .work: return "Work"
            case .school: return "School"
            case .custom(let location): return location.name
            case .newCustom: return "Saved place"
            }
        }

        var sfSymbol: String {
            switch self {
            case .home: return "house.fill"
            case .work: return "briefcase.fill"
            case .school: return "graduationcap.fill"
            case .custom, .newCustom: return "mappin.circle.fill"
            }
        }

        var existingID: UUID? {
            if case .custom(let location) = self { return location.id }
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProfileSectionHeader(title: "Saved places")

            PlaceRow(
                icon: "house.fill",
                label: "Home",
                subtitle: preferences.homeLocation?.subtitle ?? "Not set",
                isSet: preferences.homeLocation != nil,
                onTap: { editingPlaceType = .home }
            )
            PlaceRow(
                icon: "briefcase.fill",
                label: "Work",
                subtitle: preferences.workLocation?.subtitle ?? "Not set",
                isSet: preferences.workLocation != nil,
                onTap: { editingPlaceType = .work }
            )
            PlaceRow(
                icon: "graduationcap.fill",
                label: "School",
                subtitle: preferences.schoolLocation?.subtitle ?? "Not set",
                isSet: preferences.schoolLocation != nil,
                onTap: { editingPlaceType = .school }
            )

            ForEach(preferences.customLocations) { location in
                PlaceRow(
                    icon: location.sfSymbol,
                    label: location.name,
                    subtitle: location.subtitle,
                    isSet: true,
                    onTap: { editingPlaceType = .custom(location) }
                )
            }

            Button {
                editingPlaceType = .newCustom
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.bmGreenLight)
                            .frame(width: 32, height: 32)
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.bmGreen)
                    }
                    Text("Add a place")
                        .font(.custom("Fraunces", size: 14, relativeTo: .callout).weight(.semibold))
                        .foregroundStyle(Color.bmGreen)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.cardBackground)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.bmBorder).frame(height: 0.5)
                }
            }
            .buttonStyle(.plain)
        }
        .sheet(item: $editingPlaceType) { type in
            PlacePickerSheet(placeType: type)
        }
    }
}

struct PlaceRow: View {
    let icon: String
    let label: String
    let subtitle: String
    let isSet: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.bmGreenLight)
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.bmGreen)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.custom("Fraunces", size: 15, relativeTo: .callout).weight(.semibold))
                        .foregroundStyle(Color.bmText)
                    Text(subtitle)
                        .font(.custom("Fraunces", size: 12, relativeTo: .caption).weight(.medium))
                        .foregroundStyle(isSet ? Color.bmTextSecond : Color.bmBorder)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.bmBorder)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.cardBackground)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.bmBorder).frame(height: 0.5)
            }
        }
        .buttonStyle(.plain)
    }
}

struct PlacePickerSheet: View {
    let placeType: ProfilePlacesSection.PlaceType
    @EnvironmentObject var preferences: UserPreferences
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.bmTextSecond)
                    TextField("Search for a place", text: $query)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .focused($focused)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { performSearch(immediate: true) }
                    if isSearching {
                        ProgressView().scaleEffect(0.8)
                    }
                }
                .padding(12)
                .background(Color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.bmBorder, lineWidth: 0.5))
                .padding(16)

                List {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Search by address, business, park, or landmark.")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.bmTextSecond)
                            .listRowBackground(Color.clear)
                    } else if !isSearching && results.isEmpty {
                        Text("No places found")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.bmTextSecond)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(results) { place in
                            Button {
                                select(place)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(place.name)
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color.bmText)
                                    Text(place.address.isEmpty ? place.description : place.address)
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundStyle(Color.bmTextSecond)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(Color.bmBackground)
            .navigationTitle(placeType.defaultName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.bmGreen)
                }
            }
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in performSearch(immediate: false) }
    }

    private func performSearch(immediate: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()

        guard trimmed.count >= 2 else {
            results = []
            isSearching = false
            return
        }

        isSearching = true
        let location = appState.userLocation ?? appState.cameraPosition.coordinate
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 260_000_000)
            }
            guard !Task.isCancelled else { return }
            let places = (try? await BrightMapsAPI.autocomplete(query: trimmed, near: location)) ?? []
            guard !Task.isCancelled else { return }
            await MainActor.run {
                results = places
                isSearching = false
            }
        }
    }

    private func select(_ place: Place) {
        let address = place.address.isEmpty ? place.description : place.address
        var location = SavedLocation(
            id: placeType.existingID ?? UUID(),
            name: placeType.defaultName,
            subtitle: place.name,
            fullAddress: address,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            sfSymbol: placeType.sfSymbol,
            colorHex: "#1A6E3A"
        )

        if case .newCustom = placeType {
            location.name = place.name
            location.subtitle = address.isEmpty ? place.name : address
        }

        switch placeType {
        case .home:
            preferences.homeLocation = location
        case .work:
            preferences.workLocation = location
        case .school:
            preferences.schoolLocation = location
        case .custom:
            if let index = preferences.customLocations.firstIndex(where: { $0.id == location.id }) {
                preferences.customLocations[index] = location
            }
        case .newCustom:
            preferences.customLocations.append(location)
        }

        preferences.save()
        dismiss()
    }
}
