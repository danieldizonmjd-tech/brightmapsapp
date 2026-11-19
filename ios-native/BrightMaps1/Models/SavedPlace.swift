import Foundation

struct SavedPlace: Identifiable, Codable {
    var id: UUID
    var place: Place
    var savedAt: Date
    var note: String?
}
