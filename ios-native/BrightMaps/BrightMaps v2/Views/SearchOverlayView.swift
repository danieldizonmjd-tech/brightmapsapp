import SwiftUI
import CoreLocation
import Combine

final class Debouncer: ObservableObject {
    let publisher: AnyPublisher<String, Never>
    private let subject = PassthroughSubject<String, Never>()

    init(delay: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(300)) {
        publisher = subject
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .removeDuplicates()
            .debounce(for: delay, scheduler: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func send(_ value: String) {
        subject.send(value)
    }
}

@MainActor
final class AutocompleteSessionManager: ObservableObject {
    @Published private(set) var currentToken: String?

    func beginSession() {
        if currentToken == nil {
            currentToken = UUID().uuidString
        }
    }

    func consumeSelectionToken() -> String? {
        let token = currentToken
        currentToken = UUID().uuidString
        return token
    }

    func discardSession() {
        // Google groups autocomplete keystrokes and a single follow-up place-details
        // fetch into one billing session. Dropping an unfinished token prevents unrelated
        // future searches from being accidentally linked to the old session.
        currentToken = nil
    }
}

@MainActor
final class SearchResultMemory {
    static let shared = SearchResultMemory()

    private struct Entry {
        let places: [Place]
        let expiresAt: Date
    }

    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval = 10 * 60
    private let maxEntries = 80

    func places(for key: String) -> [Place]? {
        pruneExpired()
        guard let entry = entries[key], entry.expiresAt > Date() else { return nil }
        return entry.places
    }

    func store(_ places: [Place], for key: String) {
        pruneExpired()
        entries[key] = Entry(places: places, expiresAt: Date().addingTimeInterval(ttl))
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let oldestKeys = entries
                .sorted { $0.value.expiresAt < $1.value.expiresAt }
                .prefix(overflow)
                .map(\.key)
            oldestKeys.forEach { entries.removeValue(forKey: $0) }
        }
    }

    private func pruneExpired() {
        let now = Date()
        entries = entries.filter { $0.value.expiresAt > now }
    }
}

// MARK: - SearchOverlayView
struct SearchOverlayView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @FocusState private var isFocused: Bool
    @StateObject private var debouncer = Debouncer()
    @StateObject private var sessionManager = AutocompleteSessionManager()

    @State private var query: String = ""
    @State private var results: [Place] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var hasSearched: Bool = false
    @State private var lastCompletedQuery: String = ""
    @State private var selectedResultCategory: String = "All"
    @State private var isNearbyMapSearch: Bool = false
    @State private var showEmptyContent: Bool = false
    @State private var activeSearchID = UUID()
    @State private var searchErrorMessage: String? = nil
    @State private var lastNearbySearchCoordinate: CLLocationCoordinate2D? = nil
    @State private var activeNearbyType: String? = nil
    @State private var showSearchThisArea: Bool = false
    // Prevents the onChange debouncer from firing when a category button
    // programmatically sets `query`; cleared as soon as scheduleSearch sees it.
    @State private var suppressNextDebounce: Bool = false
    private let resultMemory = SearchResultMemory.shared

    private let suggestedCategories: [(label: String, category: String, nearbyType: String)] = [
        ("Food",     "restaurant",   "restaurant"),
        ("Coffee",   "cafe",         "coffee"),
        ("Gas",      "gas_station",  "gas_station"),
        ("Grocery",  "grocery",      "grocery_or_supermarket"),
        ("Pharmacy", "pharmacy",     "pharmacy"),
        ("Bank",     "bank",         "bank"),
        ("Park",     "park",         "park"),
        ("Transit",  "transit",      "transit_station"),
    ]

    @ViewBuilder
    var body: some View {
        Group {
            if isNearbyMapSearch {
                nearbyMapSearchBody
            } else {
                fullSearchBody
            }
        }
        .onAppear { activateSearchOverlay() }
        .onDisappear {
            searchTask?.cancel()
            activeSearchID = UUID()
            sessionManager.discardSession()
            appState.pendingSearchQuery = ""
            searchErrorMessage = nil
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                sessionManager.beginSession()
            }
        }
        .onChange(of: selectedResultCategory) { _, _ in
            publishNearbyPins()
        }
        .onChange(of: appState.cameraPosition) { _, newPosition in
            handleSearchCameraChange(newPosition.coordinate)
        }
        .onReceive(debouncer.publisher) { debouncedQuery in
            guard debouncedQuery == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            performSearch(query: debouncedQuery)
        }
    }

    private var fullSearchBody: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { isFocused = false }

                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.labelTertiary.opacity(0.30))
                        .frame(width: 38, height: 5)
                        .padding(.top, 10)
                        .padding(.bottom, 2)

                    searchBarRow

                    Group {
                        if query.isEmpty {
                            if showEmptyContent {
                                emptyStateContent
                            } else {
                                Spacer(minLength: 0)
                            }
                        } else {
                            queryResultsContent
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity)
                .frame(height: max(420, geo.size.height * 0.88), alignment: .top)
                .padding(.bottom, geo.safeAreaInsets.bottom)
                .background {
                    BrandGlassPanelBackground(cornerRadius: 28)
                }
                .clipShape(
                    UnevenRoundedRectangle(
                        cornerRadii: .init(topLeading: 28, bottomLeading: 0, bottomTrailing: 0, topTrailing: 28),
                        style: .continuous
                    )
                )
                .shadow(color: Color.deepNavy.opacity(0.11), radius: 12, x: 0, y: -4)
                .shadow(color: .black.opacity(0.06), radius: 4, x: 0, y: -1)
            }
        }
    }

    private var nearbyMapSearchBody: some View {
        ZStack(alignment: .bottom) {
            Color.clear.ignoresSafeArea()

            VStack {
                if showSearchThisArea {
                    Button {
                        searchCurrentMapArea()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .bold))
                            Text("Search this area")
                                .font(.brightCaption.weight(.semibold))
                        }
                        .foregroundStyle(Color.forestGreen)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .background(Color.cardBackground, in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(Color.forestGreen.opacity(0.16), lineWidth: 1)
                        }
                        .shadow(color: Color.forestGreen.opacity(0.18), radius: 14, x: 0, y: 5)
                    }
                    .buttonStyle(ScalePressStyle(scale: 0.96))
                    .padding(.top, 92)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: showSearchThisArea)

            VStack(spacing: 8) {
                Capsule()
                    .fill(Color.labelTertiary.opacity(0.28))
                    .frame(width: 38, height: 5)
                    .padding(.top, 8)

                HStack(spacing: 10) {
                    Button(action: dismiss) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.forestGreen, in: Circle())
                    }

                    ZStack(alignment: .trailing) {
                        TextField("Search nearby", text: $query)
                            .font(.brightBody.weight(.medium))
                            .focused($isFocused)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onChange(of: query) { _, newVal in scheduleSearch(query: newVal) }
                            .onSubmit { performNearbyKeywordSearch(query: query) }
                            .padding(.leading, 14)
                            .padding(.trailing, query.isEmpty ? 14 : 38)

                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                                appState.searchResults = []
                                isNearbyMapSearch = false
                                isSearching = false
                                hasSearched = false
                                lastCompletedQuery = ""
                                activeSearchID = UUID()
                                activeNearbyType = nil
                                lastNearbySearchCoordinate = nil
                                showSearchThisArea = false
                                searchTask?.cancel()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Color.labelTertiary)
                            }
                            .padding(.trailing, 12)
                        }
                    }
                    .frame(height: 46)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(Color.forestGreen.opacity(0.18), lineWidth: 1)
                    }
                }
                .padding(.horizontal, Spacing.md)

                queryResultsContent
                    .frame(maxHeight: 286)
            }
            .padding(.bottom, 10)
            .background {
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: 24, bottomLeading: 0, bottomTrailing: 0, topTrailing: 24),
                    style: .continuous
                )
                .fill(.clear)
                BrandGlassPanelBackground(cornerRadius: 24)
                    .shadow(color: Color.deepNavy.opacity(0.10), radius: 10, x: 0, y: -3)
                    .shadow(color: .black.opacity(0.05), radius: 4, x: 0, y: -1)
            }
        }
    }

    // MARK: - Search Bar Row
    private var searchBarRow: some View {
        HStack(spacing: 10) {
            // Elegant back chevron
            Button(action: dismiss) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.canopyGreen, in: Circle())
            }

            // Text field with focus-aware styling
            ZStack(alignment: .trailing) {
                TextField("Search places or addresses", text: $query)
                    .font(.brightBody)
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    .keyboardType(.default)
                    .submitLabel(.search)
                    .onChange(of: query) { _, newVal in scheduleSearch(query: newVal) }
                    .onSubmit { performSearch(query: query.trimmingCharacters(in: .whitespacesAndNewlines), distanceFirst: true) }
                    .padding(.trailing, query.isEmpty ? 0 : 32)

                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        appState.searchResults = []
                        isNearbyMapSearch = false
                        isSearching = false
                        hasSearched = false
                        lastCompletedQuery = ""
                        activeSearchID = UUID()
                        searchTask?.cancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.labelTertiary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isFocused
                            ? Color.electricGreen.opacity(0.74)
                            : Color.forestGreen.opacity(0.12),
                        lineWidth: isFocused ? 2 : 1
                    )
            }
            .shadow(
                color: isFocused ? Color.electricGreen.opacity(0.22) : .black.opacity(0.08),
                radius: isFocused ? 10 : 4, x: 0, y: 2
            )
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isFocused)

            Button("Cancel", action: dismiss)
                .font(.brightCaption.weight(.black))
                .foregroundStyle(Color.canopyGreen)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 10)
        .background {
            Color.clear
        }
    }

    // MARK: - Empty State — Explore grid + recent
    private var emptyStateContent: some View {
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                overlaySection("Explore")

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                    spacing: 14
                ) {
                    ForEach(suggestedCategories, id: \.label) { item in
                        Button {
                            performCategorySearch(label: item.label, nearbyType: item.nearbyType)
                        } label: {
                            explorePill(label: item.label, category: item.category)
                        }
                        .buttonStyle(ScalePressStyle(scale: 0.93))
                    }
                }
                .padding(.horizontal, Spacing.md)
                .padding(.bottom, Spacing.lg)

                if !appState.recentSearches.isEmpty {
                    overlaySection("Recent")
                    let recents = Array(appState.recentSearches.prefix(5))
                    ForEach(Array(recents.enumerated()), id: \.element.id) { idx, place in
                        enhancedResultRow(place: place, query: "") { select(place) }
                        if idx < recents.count - 1 { thinDivider }
                    }
                }
            }
            .padding(.bottom, Spacing.xl)
        }
    }

    // MARK: - Explore category pill
    @ViewBuilder
    private func explorePill(label: String, category: String) -> some View {
        let catColor = PlaceCategoryIcon.color(for: category)
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(catColor.opacity(0.18))
                    .frame(width: 44, height: 44)
                PlaceCategoryIcon(category: category, size: 28)
            }
            Text(label)
                .font(.brightMicro)
                .fontWeight(.semibold)
                .foregroundStyle(Color.labelPrimary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(catColor.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(catColor.opacity(0.22), lineWidth: 0.5)
                )
        }
    }

    // MARK: - Query Results
    private var queryResultsContent: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let canShowNoResults = !isSearching
            && hasSearched
            && results.isEmpty
            && trimmed.count >= 3
            && lastCompletedQuery == trimmed
            && searchErrorMessage == nil

        return ScrollView(showsIndicators: false) {
            if isSearching && query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 {
                shimmerRows
            } else if !results.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if !isNearbyMapSearch {
                        nearbySearchRow
                    }
                    if uniqueResultCategories.count > 1 {
                        categoryFilterBar
                    }
                    overlaySection(isNearbyMapSearch ? "Nearby Results" : "Results")
                    ForEach(Array(filteredResults.enumerated()), id: \.element.id) { idx, place in
                        enhancedResultRow(place: place, query: query) { select(place) }
                        if idx < filteredResults.count - 1 { thinDivider }
                    }
                }
            } else if let searchErrorMessage, trimmed.count >= 3 {
                VStack(spacing: 14) {
                    if !isNearbyMapSearch {
                        nearbySearchRow
                    }
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Color.brightAmber)
                    VStack(spacing: 4) {
                        Text("Search unavailable")
                            .font(.brightSubhead)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        Text(searchErrorMessage)
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        performSearch(query: trimmed, distanceFirst: true)
                    } label: {
                        Text("Try again")
                            .font(.brightCaption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(Color.forestGreen, in: Capsule())
                    }
                    .buttonStyle(ScalePressStyle(scale: 0.96))
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Spacing.xl)
                .padding(.top, 54)
            } else if canShowNoResults {
                VStack(spacing: 14) {
                    if !isNearbyMapSearch {
                        nearbySearchRow
                    }
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.labelTertiary)
                    VStack(spacing: 4) {
                        Text("No results")
                            .font(.brightSubhead)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        Text("Try searching nearby or use a more specific term")
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            } else if trimmed.count >= 3 {
                VStack(spacing: 0) {
                    if !isNearbyMapSearch {
                        nearbySearchRow
                    }
                    shimmerRows
                }
            }
        }
    }

    private var nearbySearchRow: some View {
        Button {
            performNearbyKeywordSearch(query: query)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Search nearby for \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                        .font(.brightSubhead.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    Text("Find establishments around the current map area")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
                Spacer()
                if isNearbyMapSearch {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.safeGreen)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 62)
        }
        .buttonStyle(.plain)
        .background(Color.accentColor.opacity(0.06))
    }

    private func activateSearchOverlay() {
        let pendingQuery = appState.pendingSearchQuery
        let pendingCategory = appState.pendingCategorySearch
        appState.pendingSearchQuery = ""
        appState.pendingCategorySearch = nil

        showEmptyContent = false

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard appState.screenState == .search else { return }
            isFocused = true

            if !pendingQuery.isEmpty {
                query = pendingQuery
                scheduleSearch(query: pendingQuery)
            } else if let pendingCategory {
                performCategorySearch(label: pendingCategory.label, nearbyType: pendingCategory.nearbyType)
            } else {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard appState.screenState == .search, query.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    showEmptyContent = true
                }
            }
        }
    }

    // MARK: - Category filter bar
    private var uniqueResultCategories: [String] {
        var seen = Set<String>()
        var categories: [String] = []
        for place in results {
            let cat = place.category
            if !seen.contains(cat) {
                seen.insert(cat)
                categories.append(cat)
            }
        }
        return categories
    }

    private var filteredResults: [Place] {
        guard selectedResultCategory != "All" else { return results }
        return results.filter { $0.category == selectedResultCategory }
    }

    private var mappableFilteredResults: [Place] {
        filteredResults.filter(isMappable)
    }

    @ViewBuilder
    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill("All", isSelected: selectedResultCategory == "All") {
                    selectedResultCategory = "All"
                }
                ForEach(uniqueResultCategories, id: \.self) { cat in
                    let label = cat.replacingOccurrences(of: "_", with: " ").capitalized
                    filterPill(label, isSelected: selectedResultCategory == cat) {
                        selectedResultCategory = cat
                    }
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func filterPill(_ label: String, isSelected: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            Text(label)
                .font(.brightCaption)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? .white : Color.labelSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.forestGreen : Color.labelTertiary.opacity(0.15))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.2, dampingFraction: 0.8), value: isSelected)
    }

    // MARK: - Enhanced result row with bold name + right chevron
    @ViewBuilder
    private func enhancedResultRow(place: Place, query: String, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: place.category, size: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name)
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.labelPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(place.address)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer(minLength: 16)

                HStack(spacing: 8) {
                    if place.distance > 0 {
                        Text(String(format: "%.1f mi", place.distance))
                            .font(.brightMicro)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.forestGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.forestGreen.opacity(0.1))
                            .clipShape(Capsule())
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 60)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shimmer loading placeholders
    private var shimmerRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { idx in
                ShimmerRow(delay: Double(idx) * 0.1)
                if idx < 4 { thinDivider }
            }
        }
        .padding(.top, Spacing.sm)
    }

    // MARK: - Helpers
    private var thinDivider: some View {
        Rectangle()
            .fill(Color.labelTertiary.opacity(0.2))
            .frame(height: 1)
            .padding(.leading, 60)
    }

    private func overlaySection(_ title: String) -> some View {
        HStack(spacing: 7) {
            Rectangle()
                .fill(Color.forestGreen)
                .frame(width: 2, height: 14)
                .clipShape(Capsule())
            Text(title.uppercased())
                .font(.brightMicro)
                .tracking(1.2)
                .foregroundStyle(Color.labelSecondary)
            Spacer()
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.md)
        .padding(.bottom, 6)
    }

    private func scheduleSearch(query: String) {
        // A category button just set `query` programmatically — don't trigger text search.
        if suppressNextDebounce {
            suppressNextDebounce = false
            return
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        if trimmed.isEmpty {
            activeSearchID = UUID()
            results = []
            appState.searchResults = []
            isNearbyMapSearch = false
            isSearching = false
            hasSearched = false
            lastCompletedQuery = ""
            searchErrorMessage = nil
            activeNearbyType = nil
            lastNearbySearchCoordinate = nil
            showSearchThisArea = false
            return
        }
        // Autocomplete: typing + debounce + min 2 chars + not cached.
        // Full text search: submit / category tap / "search this area" only.
        guard trimmed.count >= 2 else {
            activeSearchID = UUID()
            results = []
            appState.searchResults = []
            isNearbyMapSearch = false
            isSearching = false
            hasSearched = false
            lastCompletedQuery = ""
            searchErrorMessage = nil
            activeNearbyType = nil
            lastNearbySearchCoordinate = nil
            showSearchThisArea = false
            return
        }
        sessionManager.beginSession()
        hasSearched = false
        isSearching = true
        searchErrorMessage = nil
        if let cached = resultMemory.places(for: searchCacheKey(query: trimmed, near: searchAnchorCoordinate, intent: "autocomplete")) {
            results = cached
            isSearching = false
            hasSearched = true
            lastCompletedQuery = trimmed
            selectedResultCategory = "All"
            return
        }
        debouncer.send(trimmed)
    }

    private func performSearch(query: String, distanceFirst: Bool = false) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == self.query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        guard trimmed.count >= 2 else {
            activeSearchID = UUID()
            results = []
            appState.searchResults = []
            isNearbyMapSearch = false
            isSearching = false
            hasSearched = false
            lastCompletedQuery = ""
            searchErrorMessage = nil
            activeNearbyType = nil
            lastNearbySearchCoordinate = nil
            showSearchThisArea = false
            return
        }

        searchTask?.cancel()
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        isNearbyMapSearch = false
        hasSearched = false
        searchErrorMessage = nil
        appState.searchResults = []
        activeNearbyType = nil
        showSearchThisArea = false
        let location = searchAnchorCoordinate
        let sessionToken = sessionManager.currentToken
        let cacheKey = searchCacheKey(
            query: trimmed,
            near: location,
            intent: distanceFirst ? "text" : "autocomplete"
        )
        if let cached = resultMemory.places(for: cacheKey) {
            results = cached
            isSearching = false
            hasSearched = true
            lastCompletedQuery = trimmed
            selectedResultCategory = "All"
            return
        }
        searchTask = Task {
            let resolvedResults = await resolveSearchResults(
                query: trimmed,
                near: location,
                sessionToken: sessionToken,
                distanceFirst: distanceFirst
            )
            guard !Task.isCancelled else {
                await MainActor.run { isSearching = false }
                return
            }
            await MainActor.run {
                guard activeSearchID == searchID,
                      trimmed == self.query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                if !resolvedResults.failed {
                    resultMemory.store(resolvedResults.places, for: cacheKey)
                }
                results = resolvedResults.places
                isSearching = false
                hasSearched = true
                lastCompletedQuery = trimmed
                searchErrorMessage = resolvedResults.failed
                    ? "Check your connection or backend. This was a service failure, not an empty result set."
                    : nil
                selectedResultCategory = "All"
            }
        }
    }

    private struct SearchResolution {
        let places: [Place]
        let failed: Bool
    }

    private func resolveSearchResults(
        query: String,
        near location: CLLocationCoordinate2D,
        sessionToken: String?,
        distanceFirst: Bool
    ) async -> SearchResolution {
        if distanceFirst {
            do {
                let textResults = try await BrightMapsAPI.textSearch(query: query, near: location)
                if !textResults.isEmpty { return SearchResolution(places: textResults, failed: false) }
            } catch {
                do {
                    let autocompleteResults = try await BrightMapsAPI.autocomplete(
                        query: query,
                        near: location,
                        sessionToken: sessionToken
                    )
                    return SearchResolution(places: autocompleteResults, failed: false)
                } catch {
                    return SearchResolution(places: [], failed: true)
                }
            }

            do {
                let autocompleteResults = try await BrightMapsAPI.autocomplete(
                    query: query,
                    near: location,
                    sessionToken: sessionToken
                )
                return SearchResolution(places: autocompleteResults, failed: false)
            } catch {
                return SearchResolution(places: [], failed: true)
            }
        }

        do {
            let autocompleteResults = try await BrightMapsAPI.autocomplete(
                query: query,
                near: location,
                sessionToken: sessionToken
            )
            return SearchResolution(places: autocompleteResults, failed: false)
        } catch {
            return SearchResolution(places: [], failed: true)
        }
    }

    private func searchCacheKey(query: String, near location: CLLocationCoordinate2D, intent: String) -> String {
        let lat = String(format: "%.2f", location.latitude)
        let lng = String(format: "%.2f", location.longitude)
        return "\(TierManager.shared.headerValue)|\(intent)|\(query.lowercased())|\(lat),\(lng)"
    }

    /// Category pill tap — bypasses text autocomplete entirely and fetches
    /// nearby places by type, ranked by distance.  No char-count minimum needed.
    private func performCategorySearch(label: String, nearbyType: String) {
        suppressNextDebounce = true  // prevents onChange from triggering text search
        query = label
        isSearching = true
        hasSearched = false
        lastCompletedQuery = ""
        searchErrorMessage = nil
        activeNearbyType = nearbyType
        showSearchThisArea = false
        searchTask?.cancel()
        sessionManager.discardSession()  // category taps are not session-billed
        let location = searchAnchorCoordinate
        isNearbyMapSearch = true
        searchTask = Task {
            let nearby: [Place]
            do {
                nearby = try await BrightMapsAPI.fetchNearbyPlaces(
                    lat: location.latitude,
                    lng: location.longitude,
                    type: nearbyType,
                    radius: 8000
                )
            } catch {
                await MainActor.run {
                    isSearching = false
                    hasSearched = true
                    lastCompletedQuery = label
                    searchErrorMessage = "Nearby search could not reach the Places service."
                }
                return
            }
            guard !Task.isCancelled else {
                await MainActor.run { isSearching = false }
                return
            }
            await MainActor.run {
                selectedResultCategory = "All"
                results = nearby.filter(isMappable)
                publishNearbyPins()
                isSearching = false
                hasSearched = true
                lastCompletedQuery = label
                lastNearbySearchCoordinate = location
                showSearchThisArea = false
            }
        }
    }

    private func performNearbyKeywordSearch(query rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchTask?.cancel()
        isSearching = true
        hasSearched = false
        lastCompletedQuery = ""
        searchErrorMessage = nil
        activeNearbyType = nil
        showSearchThisArea = false
        isNearbyMapSearch = true
        sessionManager.discardSession()
        let location = searchAnchorCoordinate
        searchTask = Task {
            let nearby: [Place]
            do {
                nearby = try await BrightMapsAPI.textSearch(
                    query: trimmed,
                    near: location,
                    radius: 12000
                )
            } catch {
                await MainActor.run {
                    isSearching = false
                    hasSearched = true
                    lastCompletedQuery = trimmed
                    searchErrorMessage = "Nearby search could not reach the Places service."
                }
                return
            }
            guard !Task.isCancelled else {
                await MainActor.run { isSearching = false }
                return
            }
            await MainActor.run {
                selectedResultCategory = "All"
                results = nearby.filter(isMappable)
                publishNearbyPins()
                isSearching = false
                hasSearched = true
                lastCompletedQuery = trimmed
                lastNearbySearchCoordinate = location
                showSearchThisArea = false
            }
        }
    }

    private func handleSearchCameraChange(_ coordinate: CLLocationCoordinate2D) {
        guard isNearbyMapSearch,
              !isSearching,
              query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3,
              let anchor = lastNearbySearchCoordinate else { return }
        showSearchThisArea = distanceMeters(anchor, coordinate) > 650
    }

    private func searchCurrentMapArea() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let activeNearbyType {
            performCategorySearch(label: trimmed, nearbyType: activeNearbyType)
        } else {
            performNearbyKeywordSearch(query: trimmed)
        }
    }

    private func distanceMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func publishNearbyPins() {
        guard isNearbyMapSearch else { return }
        appState.searchResults = mappableFilteredResults
    }

    private func isMappable(_ place: Place) -> Bool {
        place.coordinate.latitude != 0 || place.coordinate.longitude != 0
    }

    private func select(_ place: Place) {
        isFocused = false
        let consumedSessionToken = sessionManager.consumeSelectionToken()
        Task {
            var resolved = place
            if place.coordinate.latitude == 0 && place.coordinate.longitude == 0,
               let placeId = place.placeId, !placeId.isEmpty {
                resolved = (try? await BrightMapsAPI.fetchPlaceDetail(
                    placeId: placeId,
                    near: searchAnchorCoordinate,
                    sessionToken: consumedSessionToken,
                    enriched: false
                )) ?? place
            }
            appState.addRecentSearch(resolved)
            appState.selectedDestination = resolved
            await appState.fetchRoutes(to: resolved.coordinate)
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            dismiss()
        }
    }

    private func dismiss() {
        isFocused = false
        searchTask?.cancel()
        activeSearchID = UUID()
        sessionManager.discardSession()
        query = ""
        results = []
        appState.searchResults = []
        isNearbyMapSearch = false
        lastCompletedQuery = ""
        hasSearched = false
        isSearching = false
        searchErrorMessage = nil
        activeNearbyType = nil
        lastNearbySearchCoordinate = nil
        showSearchThisArea = false
        appState.pendingSearchQuery = ""
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            appState.screenState = .home
        }
    }

    private var searchAnchorCoordinate: CLLocationCoordinate2D {
        locationManager.userLocation?.coordinate
            ?? appState.userLocation
            ?? appState.cameraPosition.coordinate
    }
}

// MARK: - Shimmer Row (pulsing skeleton placeholder)
private struct ShimmerRow: View {
    var delay: Double = 0
    @State private var shimmerOpacity: CGFloat = 1.0

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.labelTertiary.opacity(0.18))
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                Capsule()
                    .fill(Color.labelTertiary.opacity(0.18))
                    .frame(width: 140, height: 13)
                Capsule()
                    .fill(Color.labelTertiary.opacity(0.12))
                    .frame(width: 100, height: 11)
            }
            Spacer()
            Capsule()
                .fill(Color.labelTertiary.opacity(0.12))
                .frame(width: 40, height: 13)
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 60)
        .opacity(shimmerOpacity)
        .onAppear {
            withAnimation(
                .easeInOut(duration: 0.8)
                    .repeatForever(autoreverses: true)
                    .delay(delay)
            ) {
                shimmerOpacity = 0.35
            }
        }
    }
}

#Preview {
    SearchOverlayView()
        .environmentObject(AppState())
}
