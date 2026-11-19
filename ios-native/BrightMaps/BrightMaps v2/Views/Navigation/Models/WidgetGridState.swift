import Foundation

struct WidgetGridState: Codable, Equatable {
    var slots: [NavWidgetType?] = [nil, nil, nil, nil]

    enum CodingKeys: String, CodingKey {
        case slots
    }

    init(slots: [NavWidgetType?] = [nil, nil, nil, nil]) {
        let normalized = Array(slots.prefix(4))
        self.slots = normalized + Array(repeating: nil, count: max(0, 4 - normalized.count))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawSlots = (try? container.decode([String?].self, forKey: .slots)) ?? []
        self.init(slots: rawSlots.prefix(4).map { raw in
            guard let raw else { return nil }
            return NavWidgetType(rawValue: raw)
        })
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(slots.map { $0?.rawValue }, forKey: .slots)
    }

    var occupiedCount: Int { slots.compactMap { $0 }.count }

    mutating func place(_ widget: NavWidgetType, at index: Int) {
        guard slots.indices.contains(index) else { return }

        if let currentIndex = slots.firstIndex(where: { $0 == widget }) {
            if currentIndex != index {
                slots.swapAt(currentIndex, index)
            }
            return
        }

        slots[index] = widget
    }

    mutating func remove(at index: Int) {
        guard slots.indices.contains(index) else { return }
        slots[index] = nil
    }

    mutating func swap(from: Int, to: Int) {
        guard slots.indices.contains(from), slots.indices.contains(to) else { return }
        slots.swapAt(from, to)
    }

    var availableWidgets: [NavWidgetType] {
        let placed = Set(slots.compactMap { $0 })
        return NavWidgetType.allCases.filter { !placed.contains($0) }
    }
}
