import MapKit
import SwiftUI

struct FreePlaceCard: View {
    let item: MKMapItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name ?? "Unknown place")
                .font(.custom("Fraunces", size: 20, relativeTo: .title3))
                .foregroundStyle(Color.labelPrimary)

            if let address = item.placemark.title, !address.isEmpty {
                Text(address)
                    .font(.custom("Plus Jakarta Sans", size: 14, relativeTo: .body))
                    .foregroundStyle(.secondary)
            }

            ComfortScoreBadge(coordinate: item.placemark.coordinate)

            UpgradeTeaser(message: "See hours and ratings with BrightMaps Pro")
        }
        .padding()
    }
}

struct ComfortScoreBadge: View {
    let coordinate: CLLocationCoordinate2D

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 12, weight: .semibold))
            Text("Comfort-aware routing available")
                .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption).weight(.semibold))
        }
        .foregroundStyle(Color.forestGreen)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.forestGreen.opacity(0.10), in: Capsule())
        .accessibilityLabel("Comfort-aware routing available")
        .onAppear {
            _ = coordinate
        }
    }
}

struct UpgradeTeaser: View {
    let message: String
    var minimumSessions: Int = 3

    var body: some View {
        if BrightMapsSessionTracker.activeSessionCount > minimumSessions,
           !FeatureGate.isEnabled(.placeDetailCards) {
            FeatureTeaser(
                featureName: "See hours and ratings",
                reason: message,
                onUpgradeTap: {
                    NotificationCenter.default.post(name: .brightMapsShowPaywall, object: nil)
                }
            )
        }
    }
}

extension Notification.Name {
    static let brightMapsShowPaywall = Notification.Name("brightMapsShowPaywall")
}
