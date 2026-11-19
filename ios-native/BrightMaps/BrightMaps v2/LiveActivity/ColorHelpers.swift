import SwiftUI

func comfortScoreColor(_ score: Int) -> Color {
    switch score {
    case 85...100: return Color(hex: "#0F6E56")
    case 70...84: return Color(hex: "#5A9E87")
    case 55...69: return Color(hex: "#D4A843")
    case 40...54: return Color(hex: "#BA7517")
    default: return Color(hex: "#C0392B")
    }
}

func severityColor(_ severity: String) -> Color {
    switch severity {
    case "good", "low", "comfortable": return Color(hex: "#0F6E56")
    case "moderate", "warm": return Color(hex: "#BA7517")
    case "poor", "high", "hot": return Color(hex: "#C0392B")
    default: return Color.secondary
    }
}

