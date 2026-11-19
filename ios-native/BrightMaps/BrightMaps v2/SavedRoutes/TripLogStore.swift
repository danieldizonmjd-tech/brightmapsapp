import Foundation
import Combine

final class TripLogStore: ObservableObject {
    @Published var entries: [TripLogEntry] = []
    @Published var savedRoutes: [SavedRoute] = []

    static let entriesKey = "brightmaps.tripLog.v1"
    static let savedRoutesKey = "brightmaps.savedRoutes.v1"

    init() {
        load()
    }

    func addEntry(_ entry: TripLogEntry) {
        entries.insert(entry, at: 0)
        saveEntries()
    }

    func deleteEntry(id: UUID) {
        entries.removeAll { $0.id == id }
        saveEntries()
    }

    func updateNotes(id: UUID, notes: String) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].notes = notes
            saveEntries()
        }
    }

    func saveRoute(_ route: SavedRoute) {
        if let index = savedRoutes.firstIndex(where: { $0.id == route.id }) {
            savedRoutes[index] = route
        } else {
            savedRoutes.append(route)
        }
        saveSavedRoutes()
    }

    func deleteRoute(id: UUID) {
        savedRoutes.removeAll { $0.id == id }
        saveSavedRoutes()
    }

    func toggleFavorite(id: UUID) {
        if let index = savedRoutes.firstIndex(where: { $0.id == id }) {
            savedRoutes[index].isFavorite.toggle()
            saveSavedRoutes()
        }
    }

    func clearAllData() {
        entries = []
        savedRoutes = []
        Self.clearPersistentData()
    }

    static func clearPersistentData() {
        UserDefaults.standard.removeObject(forKey: entriesKey)
        UserDefaults.standard.removeObject(forKey: savedRoutesKey)
    }

    var averageShadePercent: Double {
        guard !meaningfulEntries.isEmpty else { return 0 }
        return meaningfulEntries.map(\.averageShadePercent).reduce(0, +) / Double(meaningfulEntries.count)
    }

    var totalCaloriesFormatted: String {
        let total = meaningfulEntries.map(\.caloriesBurned).reduce(0, +)
        return total >= 1000 ? String(format: "%.1fk", Double(total) / 1000) : "\(total)"
    }

    var meaningfulEntries: [TripLogEntry] {
        entries.filter { entry in
            entry.distanceMiles >= 0.10 && entry.durationMinutes >= 2
        }
    }

    var entriesGroupedByDay: [(date: Date, entries: [TripLogEntry])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries) {
            calendar.startOfDay(for: $0.startedAt)
        }
        return grouped
            .sorted { $0.key > $1.key }
            .map { ($0.key, $0.value.sorted { $0.startedAt > $1.startedAt }) }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Self.entriesKey),
           let decoded = try? JSONDecoder().decode([TripLogEntry].self, from: data) {
            entries = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.savedRoutesKey),
           let decoded = try? JSONDecoder().decode([SavedRoute].self, from: data) {
            savedRoutes = decoded
        }
    }

    private func saveEntries() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.entriesKey)
        }
    }

    private func saveSavedRoutes() {
        if let data = try? JSONEncoder().encode(savedRoutes) {
            UserDefaults.standard.set(data, forKey: Self.savedRoutesKey)
        }
    }
}
