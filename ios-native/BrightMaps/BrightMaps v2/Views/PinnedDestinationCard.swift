// MARK: — Pinned Destination Card
// Rises from the bottom of the map when the user long-presses to drop a pin.
// Shows the shade path preview (strip + headline + best departure time)
// before the user commits to navigation.

import SwiftUI
import CoreLocation

struct PinnedDestinationCard: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            header
            if let preview = appState.pinnedPreview {
                previewContent(preview)
            } else {
                loadingContent
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.lg)
        .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: Color.black.opacity(0.14), radius: 20, x: 0, y: 8)
        .padding(.horizontal, Spacing.md)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear {
            print("[BrightMaps] PinnedDestinationCard initialized")
        }
    }

    // MARK: - Header
    private var header: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 16, weight: .semibold))  // fixed-dimension icon
                .foregroundStyle(Color.forestGreenLight)
            Text("Pinned location")
                .font(.cardTitle)
                .foregroundStyle(Color.textPrimary)
            Spacer(minLength: Spacing.sm)
            Button {
                appState.dismissPinnedPreview()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))  // fixed-dimension icon
                    .foregroundStyle(Color.textMuted)
            }
            .accessibilityLabel("Dismiss pin preview")
        }
    }

    // MARK: - Loaded preview
    @ViewBuilder
    private func previewContent(_ preview: PinnedRoutePreview) -> some View {
        if preview.stripBuckets.isEmpty {
            Text("Shade data isn't available for \(preview.city) yet")
                .font(.bodyRegular)
                .foregroundStyle(Color.textSecondary)
        } else {
            ShadeStripView(buckets: preview.stripBuckets, height: 8)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm / 2))
        }

        Text(preview.shadeHeadline)
            .font(.bodyMedium)
            .foregroundStyle(Color.textPrimary)

        if preview.isAreaEstimate {
            Text("Shade estimate · area average")
                .font(.label)
                .textCase(.uppercase)
                .foregroundStyle(Color.textMuted)
        }

        HStack(spacing: Spacing.sm) {
            Text(preview.distanceLabel)
            Text("·")
            Text(preview.durationLabel)
            Text("·")
            Text(preview.cpcsLabel)
        }
        .font(.brightCaption)
        .foregroundStyle(Color.textSecondary)

        Text(preview.bestDepartureLabel)
            .font(.brightCaption)
            .foregroundStyle(Color.textSecondary)

        HStack(spacing: Spacing.sm) {
            Button {
                appState.navigateToPinnedDestination()
            } label: {
                Text("Navigate")
                    .font(.buttonPrimary)
                    .foregroundStyle(Color.textInverse)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.md)
                    .background(Color.forestGreenLight, in: RoundedRectangle(cornerRadius: Radius.pill))
            }

            Button {
                savePinnedDestination(preview)
            } label: {
                Text("Save")
                    .font(.buttonPrimary)
                    .foregroundStyle(Color.forestGreenLight)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)
                    .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: Radius.pill))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.pill)
                            .strokeBorder(Color.divider, lineWidth: 1)
                    )
            }
        }
    }

    // MARK: - Loading
    private var loadingContent: some View {
        ShadeStripView(buckets: [], height: 8)
            .shimmer()
    }

    // MARK: - Actions
    private func savePinnedDestination(_ preview: PinnedRoutePreview) {
        guard let coordinate = appState.pinnedCoordinate else { return }
        guard FeatureGate.isEnabled(.savedLocations) else {
            PaywallCoordinator.shared.present()
            return
        }
        let place = Place(
            id: UUID(),
            placeId: nil,
            name: "Pinned destination",
            address: preview.city,
            coordinate: coordinate,
            category: "pin",
            rating: 0,
            distance: 0,
            isOpen: nil,
            hours: "",
            description: preview.shadeHeadline
        )
        Task { @MainActor in
            try? await SavedRoutesManager.shared.saveLocation(place, label: preview.cpcsLabel)
            appState.dismissPinnedPreview()
        }
    }
}
