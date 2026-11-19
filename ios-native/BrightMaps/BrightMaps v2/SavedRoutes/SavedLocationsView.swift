import SwiftUI

struct SavedLocationsView: View {
    @EnvironmentObject var preferences: UserPreferences

    private var allLocations: [(label: String, icon: String, location: SavedLocation?)] {
        [
            ("Home", "house.fill", preferences.homeLocation),
            ("Work", "briefcase.fill", preferences.workLocation),
            ("School", "graduationcap.fill", preferences.schoolLocation)
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(allLocations, id: \.label) { item in
                    if let location = item.location {
                        SavedLocationCard(location: location, icon: item.icon, label: item.label)
                            .padding(.horizontal, 16)
                    }
                }

                ForEach(preferences.customLocations) { location in
                    SavedLocationCard(location: location, icon: location.sfSymbol, label: location.name)
                        .padding(.horizontal, 16)
                }

                if preferences.homeLocation == nil &&
                    preferences.workLocation == nil &&
                    preferences.schoolLocation == nil &&
                    preferences.customLocations.isEmpty {
                    EmptyStateView(
                        icon: "mappin.and.ellipse",
                        title: "No saved locations",
                        subtitle: "Add home, work, and custom places in your profile."
                    )
                    .padding(.top, 60)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
    }
}

struct SavedLocationCard: View {
    let location: SavedLocation
    let icon: String
    let label: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.bmGreenLight)
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.bmGreen)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.bmText)
                Text(location.subtitle)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }
            Spacer()
            Button {
                NotificationCenter.default.post(name: .navigateToLocation, object: location)
            } label: {
                Text("Go")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.bmGreen)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.bmBorder, lineWidth: 0.5))
    }
}

extension Notification.Name {
    static let navigateToLocation = Notification.Name("brightmaps.navigateToLocation")
}
