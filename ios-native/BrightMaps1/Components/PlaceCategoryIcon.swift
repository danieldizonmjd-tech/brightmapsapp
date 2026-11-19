import SwiftUI

// MARK: - PlaceCategoryIcon
struct PlaceCategoryIcon: View {
    var category: String
    var size: CGFloat = 36

    var body: some View {
        Circle()
            .fill(categoryColor(for: category))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: categorySymbol(for: category))
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }

    func categoryColor(for category: String) -> Color {
        switch category.lowercased() {
        case "park":     return .sageGreen
        case "food":     return .brightAmber
        case "transit":  return .skyBlue
        case "shopping": return .purple
        default:         return .labelSecondary
        }
    }

    func categorySymbol(for category: String) -> String {
        switch category.lowercased() {
        case "park":     return "leaf.fill"
        case "food":     return "fork.knife"
        case "transit":  return "tram.fill"
        case "shopping": return "bag.fill"
        case "fitness":  return "figure.walk"
        case "medical":  return "cross.fill"
        case "school":   return "book.closed.fill"
        default:         return "mappin.fill"
        }
    }
}

#Preview {
    HStack(spacing: 12) {
        PlaceCategoryIcon(category: "park")
        PlaceCategoryIcon(category: "food")
        PlaceCategoryIcon(category: "transit")
        PlaceCategoryIcon(category: "shopping")
        PlaceCategoryIcon(category: "default")
    }
    .padding()
}
