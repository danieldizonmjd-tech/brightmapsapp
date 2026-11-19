import SwiftUI

// MARK: - SearchResultRow
struct SearchResultRow: View {
    var place: Place
    var query: String = ""
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                PlaceCategoryIcon(category: place.category, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    highlightedName
                        .font(.brightSubhead)
                        .foregroundStyle(Color.labelPrimary)

                    Text(place.address)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer(minLength: 16)

                VStack(alignment: .trailing, spacing: 4) {
                    if place.rating > 0 {
                        Text(String(format: "★ %.1f", place.rating))
                            .font(.brightMicro)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.brightAmber)
                    }
                    if place.distance > 0 {
                        Text(String(format: "%.1f mi", place.distance))
                            .font(.brightMicro)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.forestGreen)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.forestGreen.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    if let isOpen = place.isOpen {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(isOpen ? Color.safeGreen : Color.dangerRed)
                                .frame(width: 6, height: 6)
                            Text(isOpen ? "Open" : "Closed")
                                .font(.brightMicro)
                                .foregroundStyle(isOpen ? Color.safeGreen : Color.dangerRed)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 60)
        }
        .buttonStyle(.plain)
    }

    // Bold-highlights the matched portion in forestGreen
    private var highlightedName: Text {
        guard !query.isEmpty else { return Text(place.name) }
        let name = place.name
        let lower = name.lowercased()
        let q = query.lowercased()
        guard let range = lower.range(of: q) else { return Text(name) }
        let before = String(name[name.startIndex..<range.lowerBound])
        let matched = String(name[range])
        let after   = String(name[range.upperBound...])
        return Text("\(before)\(Text(matched).bold().foregroundStyle(Color.forestGreen))\(after)")
    }
}

#Preview {
    VStack(spacing: 0) {
        ForEach(Place.hardcodedPlaces.prefix(4)) { place in
            SearchResultRow(place: place, query: "park", onTap: {})
            Divider().padding(.leading, 60)
        }
    }
    .background(Color.sheetBackground)
}
