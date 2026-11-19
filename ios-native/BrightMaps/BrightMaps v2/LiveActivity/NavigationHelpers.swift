import Foundation

func directionSymbol(for instruction: String) -> String {
    let text = instruction.lowercased()
    if text.contains("left") { return "arrow.turn.up.left" }
    if text.contains("right") { return "arrow.turn.up.right" }
    if text.contains("straight") || text.contains("continue") { return "arrow.up" }
    if text.contains("arrive") || text.contains("destination") { return "mappin.circle.fill" }
    return "arrow.up"
}

