import SwiftUI

struct RouteBadgeStrip: View {
    let classifications: [RouteClassification]
    var maxVisible: Int = 4
    var showUpgradeAction: () -> Void = { PaywallCoordinator.shared.present() }
    @State private var showAllBadges = false

    private var sortedBadges: [RouteClassification] {
        classifications.sorted { $0.displayPriority < $1.displayPriority }
    }

    private var visibleBadges: [RouteClassification] {
        showAllBadges ? sortedBadges : Array(sortedBadges.prefix(maxVisible))
    }

    private var overflowCount: Int {
        max(0, sortedBadges.count - maxVisible)
    }

    var body: some View {
        if !classifications.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(visibleBadges.enumerated()), id: \.element.id) { index, badge in
                        BadgePillProGated(classification: badge, showUpgradeAction: showUpgradeAction)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.8)
                                    .combined(with: .opacity)
                                    .animation(.spring(response: 0.4, dampingFraction: 0.7).delay(Double(index) * 0.05)),
                                removal: .opacity
                            ))
                    }

                    if overflowCount > 0 && !showAllBadges {
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                showAllBadges = true
                            }
                        } label: {
                            Text("+\(overflowCount)")
                                .font(.brightCaption.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.78))
                                .frame(height: 26)
                                .padding(.horizontal, 10)
                                .background(Color.white.opacity(0.10), in: Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 30)
        }
    }
}

struct RouteBadgeIconRow: View {
    let classifications: [RouteClassification]
    var maxVisible: Int = 3
    var showUpgradeAction: () -> Void = { PaywallCoordinator.shared.present() }

    private var sortedBadges: [RouteClassification] {
        classifications.sorted { $0.displayPriority < $1.displayPriority }
    }

    private var visibleBadges: [RouteClassification] {
        Array(sortedBadges.prefix(maxVisible))
    }

    private var overflowCount: Int {
        max(0, sortedBadges.count - maxVisible)
    }

    var body: some View {
        if !visibleBadges.isEmpty {
            HStack(spacing: 6) {
                ForEach(visibleBadges) { badge in
                    BadgeIconButton(classification: badge, showUpgradeAction: showUpgradeAction)
                }

                if overflowCount > 0 {
                    Text("+\(overflowCount)")
                        .font(.brightNano.weight(.black))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.white.opacity(0.20), lineWidth: 0.5)
                        )
                        .accessibilityLabel("\(overflowCount) more route badges")
                }
            }
        }
    }
}

struct RouteBadgeIconSkeleton: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 28, height: 28)
                    .shimmer()
            }
        }
        .accessibilityLabel("Loading route badges")
    }
}

private struct BadgeIconButton: View {
    let classification: RouteClassification
    let showUpgradeAction: () -> Void
    @State private var showDetail = false

    @MainActor
    private var isLocked: Bool {
        classification.isProExclusive && !BrightMapsDeviceIdentity.hasProAccess
    }

    var body: some View {
        Button {
            if isLocked {
                showUpgradeAction()
            } else {
                showDetail = true
            }
        } label: {
            Image(systemName: isLocked ? "lock.fill" : classification.badgeIcon)
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(isLocked ? Color.proAccent : classification.badgeColor)
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            (isLocked ? Color.proAccent : classification.badgeColor).opacity(0.42),
                            lineWidth: 0.7
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(classification.displayLabel). \(classification.displaySublabel ?? "Route badge")")
        .sheet(isPresented: $showDetail) {
            BadgeDetailSheet(classification: classification)
        }
    }
}

struct BadgePill: View {
    let classification: RouteClassification
    @State private var showDetail = false

    var body: some View {
        Button {
            showDetail = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: classification.badgeIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(classification.badgeColor)

                Text(classification.displayLabel)
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(classification.badgeColor)
                    .minimumScaleFactor(0.82)

                if classification.isTimeSensitive {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(classification.badgeColor.opacity(0.72))
                }
            }
            .frame(height: 26)
            .padding(.horizontal, 12)
            .background(Color.badgeBackground(classification.badgeColorHex), in: Capsule())
            .overlay(Capsule().stroke(Color.badgeBorder(classification.badgeColorHex), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(classification.displayLabel). \(classification.displaySublabel ?? "Route badge")")
        .sheet(isPresented: $showDetail) {
            BadgeDetailSheet(classification: classification)
        }
    }
}

struct BadgePillProGated: View {
    let classification: RouteClassification
    let showUpgradeAction: () -> Void

    @MainActor
    private var isLocked: Bool {
        classification.isProExclusive && !BrightMapsDeviceIdentity.hasProAccess
    }

    var body: some View {
        if isLocked {
            Button(action: showUpgradeAction) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(classification.displayLabel)
                        .font(.brightCaption.weight(.semibold))
                        .minimumScaleFactor(0.82)
                }
                .foregroundStyle(Color.proAccent)
                .frame(height: 26)
                .padding(.horizontal, 12)
                .background(Color.proAccent.opacity(0.15), in: Capsule())
                .overlay(Capsule().stroke(Color.proAccent.opacity(0.45), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(classification.displayLabel) is included with BrightMaps Pro")
        } else {
            BadgePill(classification: classification)
        }
    }
}

extension RouteClassification {
    var isProExclusive: Bool {
        key == .shadeOptimized || key == .canopyWalk
    }
}
