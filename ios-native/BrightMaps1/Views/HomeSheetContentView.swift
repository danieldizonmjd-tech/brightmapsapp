import SwiftUI

// MARK: - HomeSheetContentView
struct HomeSheetContentView: View {
    @EnvironmentObject var appState: AppState

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12:  return "Good morning, Ilyess ☀️"
        case 12..<17: return "Good afternoon, Ilyess 🌤"
        case 17..<21: return "Good evening, Ilyess 🌆"
        default:      return "Good night, Ilyess 🌙"
        }
    }

    private let quickActions: [(String, String, Color)] = [
        ("🌿", "Greenest",   .sageGreen),
        ("🌤", "Most Shade", .skyBlue),
        ("🚶", "Quietest",   .brightAmber)
    ]

    private let recentPlaces = Array(Place.hardcodedPlaces.prefix(4))
    private let savedPlacesSample = Array(Place.hardcodedPlaces.prefix(3))

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Greeting
            Text(greeting)
                .font(.brightHeadline)
                .foregroundStyle(Color.labelPrimary)
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.sm)

            // Search bar pill
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    appState.screenState = .search
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.labelSecondary)
                    Text("Where to?")
                        .font(.brightBody)
                        .foregroundStyle(Color.labelTertiary)
                    Spacer()
                }
                .padding(.horizontal, Spacing.md)
                .frame(height: 52)
                .background(Color.cardBackground)
                .clipShape(Capsule())
                .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                        x: ShadowToken.card.x, y: ShadowToken.card.y)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, Spacing.md)

            // Quick action chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(quickActions, id: \.1) { emoji, label, color in
                        QuickActionChip(emoji: emoji, label: label, color: color) {
                            appState.screenState = .search
                        }
                    }
                }
                .padding(.horizontal, Spacing.md)
            }
            .padding(.bottom, Spacing.md)

            // Recent section
            SectionHeader(title: "Recent")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(recentPlaces) { place in
                        RecentPlaceCard(place: place) {
                            appState.selectedDestination = place
                            appState.screenState = .placeDetail
                        }
                    }
                }
                .padding(.horizontal, Spacing.md)
            }
            .padding(.bottom, Spacing.md)

            // Saved places section
            SectionHeader(title: "Saved Places")

            VStack(spacing: 0) {
                ForEach(Array(savedPlacesSample.enumerated()), id: \.element.id) { idx, place in
                    Button {
                        appState.selectedDestination = place
                        appState.screenState = .placeDetail
                    } label: {
                        HStack(spacing: 12) {
                            PlaceCategoryIcon(category: place.category, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .font(.brightSubhead)
                                    .foregroundStyle(Color.labelPrimary)
                                Text(place.address)
                                    .font(.brightCaption)
                                    .foregroundStyle(Color.labelSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.labelTertiary)
                        }
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)

                    if idx < savedPlacesSample.count - 1 {
                        Divider().padding(.leading, 60)
                    }
                }
            }

            Button {
                appState.screenState = .search
            } label: {
                Text("See all →")
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.brightAmber)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
    }
}

// MARK: - Supporting Subviews

private struct SectionHeader: View {
    var title: String
    var body: some View {
        Text(title.uppercased())
            .font(.brightMicro)
            .tracking(1.2)
            .foregroundStyle(Color.labelSecondary)
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, 8)
    }
}

private struct QuickActionChip: View {
    var emoji: String
    var label: String
    var color: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(emoji)
                    .font(.system(size: 14))
                Text(label)
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(color)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct RecentPlaceCard: View {
    var place: Place
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                PlaceCategoryIcon(category: place.category, size: 40)
                Text(place.name)
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
                    .multilineTextAlignment(.leading)
                Text(String(format: "%.1f mi", place.distance))
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(12)
            .frame(width: 120, alignment: .leading)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                    x: ShadowToken.card.x, y: ShadowToken.card.y)
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    HomeSheetContentView()
        .environmentObject(AppState())
        .background(Color.sheetBackground)
}
