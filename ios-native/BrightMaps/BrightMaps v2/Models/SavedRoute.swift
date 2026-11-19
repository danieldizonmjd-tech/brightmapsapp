import Foundation

struct SavedRoute: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var originName: String
    var destinationName: String
    var distanceMiles: Double
    var estimatedMinutes: Int
    var shadePercent: Double
    var canopyPercent: Double
    var gradeLabel: String
    var preferenceUsed: String
    var isFavorite: Bool = false
    var createdAt: Date = Date()
    var encodedPolyline: String
    var transportMode: String
    var tags: [String]

    var distanceFormatted: String {
        String(format: "%.1f mi", distanceMiles)
    }
}
