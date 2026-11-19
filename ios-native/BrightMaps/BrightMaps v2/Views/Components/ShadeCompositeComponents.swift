// MARK: — Composite Shade Components
// Surfaces for the three-tier fused shade data: tier badge, composite
// breakdown card, post-trip shade profile pills, and the one-time
// building-shadow callout. All values are server-provided; these views
// only map them to display.

import SwiftUI

// MARK: - ShadeTierBadge
/// Small pill on route cards surfacing which shade data tier the route uses.
struct ShadeTierBadge: View {
    let tier: String?

    private var badge: (label: String, color: Color)? {
        switch tier {
        case "full_fusion":
            return ("BUILDING + TREE", .shadeCombined)
        case "nlcd_national":
            return ("TREE CANOPY", .shadeTree)
        case "canopy_fallback":
            return ("EST.", .shadeUnknown)
        default:
            return nil
        }
    }

    var body: some View {
        if let badge {
            Text(badge.label)
                .font(.label)
                .foregroundStyle(badge.color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(badge.color.opacity(0.12), in: Capsule())
        }
    }
}

// MARK: - ShadeTierDisclosureView
/// The honest data-source line shown under shade surfaces.
struct ShadeTierDisclosureView: View {
    let route: Route

    var body: some View {
        if let disclosure = route.shadeTierDisclosure {
            Text(disclosure)
                .font(.label)
                .foregroundStyle(Color.textMuted)
        }
    }
}

// MARK: - ShadeBreakdownCard
/// The composite tree/building/sun breakdown for full-fusion routes.
/// Lower tiers fall back to the existing simple percentage display.
struct ShadeBreakdownCard: View {
    let route: Route
    @State private var barsRevealed = false

    private struct SourceRow: Identifiable {
        let id: String
        let type: ShadeType
        let pct: Double
    }

    private var rows: [SourceRow] {
        guard let breakdown = route.shadeBreakdown else { return [] }
        // Combined overlap is folded into tree + building, never its own bar.
        let tree = breakdown.tree + breakdown.combined * 0.5
        let building = breakdown.building + breakdown.combined * 0.5
        return [
            SourceRow(id: "tree", type: .tree, pct: tree),
            SourceRow(id: "building", type: .building, pct: building),
            SourceRow(id: "exposed", type: .exposed, pct: breakdown.exposed),
        ].filter { $0.pct > 2 }
    }

    var body: some View {
        if route.showsCompositeShadeBreakdown, !rows.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("SHADE BREAKDOWN")
                    .font(.label)
                    .foregroundStyle(Color.textMuted)

                ShadeStripView(
                    segments: route.shadeSegments,
                    height: 12,
                    cornerRadius: Spacing.xs,
                    animated: true,
                    showSourceLegend: route.presentShadeTypes.count > 1
                )

                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    sourceBar(row, index: index)
                }

                if let prose = route.shadeProseSummary, !prose.isEmpty {
                    Text(prose)
                        .font(.bodyRegular)
                        .italic()
                        .foregroundStyle(Color.textSecondary)
                        .padding(.top, Spacing.xs)
                }

                ShadeTierDisclosureView(route: route)
                    .padding(.top, Spacing.xs)
            }
            .onAppear {
                guard !barsRevealed else { return }
                withAnimation(.spring(duration: 0.4)) { barsRevealed = true }
            }
        }
    }

    private func sourceBar(_ row: SourceRow, index: Int) -> some View {
        HStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: row.type.icon)
                    .font(.captionMedium)
                    .foregroundStyle(row.type.color)
                    .frame(width: 18)
                Text(row.type.label)
                    .font(.bodyMedium)
                    .foregroundStyle(Color.textPrimary)
            }
            .frame(width: 150, alignment: .leading)

            GeometryReader { geo in
                Capsule()
                    .fill(row.type.color)
                    .frame(
                        width: barsRevealed ? geo.size.width * min(1, row.pct / 100.0) : 0,
                        height: 6
                    )
                    .frame(maxHeight: .infinity, alignment: .center)
                    .animation(.spring(duration: 0.4).delay(Double(index) * 0.1), value: barsRevealed)
            }
            .frame(height: 12)

            Text("\(Int(row.pct.rounded()))%")
                .font(.bodyMedium)
                .foregroundStyle(row.type.color)
                .frame(width: 44, alignment: .trailing)
                .monospacedDigit()
        }
    }
}

// MARK: - ShadeProfilePills
/// Post-trip composition pills: the actual shade mix the user walked through.
/// Only rendered for full-fusion tier routes.
struct ShadeProfilePills: View {
    let route: Route

    private var pills: [(type: ShadeType, pct: Double)] {
        guard route.shadeTier == "full_fusion", let breakdown = route.shadeBreakdown else { return [] }
        let tree = breakdown.tree + breakdown.combined * 0.5
        let building = breakdown.building + breakdown.combined * 0.5
        return [
            (ShadeType.tree, tree),
            (ShadeType.building, building),
            (ShadeType.exposed, breakdown.exposed),
        ].filter { $0.1 > 2 }
    }

    var body: some View {
        if !pills.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("YOUR SHADE PROFILE")
                    .font(.label)
                    .foregroundStyle(Color.textMuted)

                HStack(spacing: Spacing.sm) {
                    ForEach(pills, id: \.type) { pill in
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: pill.type.icon)
                                .font(.brightSmall)
                            Text("\(Int(pill.pct.rounded()))% \(shortLabel(pill.type))")
                                .font(.captionMedium)
                        }
                        .foregroundStyle(pill.type.color)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xs)
                        .background(pill.type.color.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
    }

    private func shortLabel(_ type: ShadeType) -> String {
        switch type {
        case .tree, .national: return "tree"
        case .building: return "building"
        case .combined, .mixed: return "mixed"
        case .exposed: return "sun"
        case .night: return "night"
        case .unknown: return "unknown"
        }
    }
}

// MARK: - BuildingShadowCalloutView
/// One-time callout shown after the user's first completed route that
/// included building shadow data. Dismissed on tap, never shown again.
struct BuildingShadowCalloutView: View {
    @Binding var isVisible: Bool

    static let seenKey = "hasSeenBuildingShadowCallout"

    static func shouldShow(for route: Route) -> Bool {
        route.buildingShadowsIncluded && !UserDefaults.standard.bool(forKey: seenKey)
    }

    var body: some View {
        if isVisible {
            HStack(alignment: .top, spacing: Spacing.sm) {
                Text("✦")
                    .font(.captionMedium)
                    .foregroundStyle(Color.forestGreenLight)
                VStack(alignment: .leading, spacing: 2) {
                    Text("BrightMaps now tracks building shadows")
                        .font(.captionMedium)
                        .foregroundStyle(Color.textPrimary)
                    Text("Your shade score reflects actual shadow coverage at the time you walked.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.sm)
            .background(Color.surfacePrimary)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.forestGreenLight)
                    .frame(width: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .onTapGesture {
                UserDefaults.standard.set(true, forKey: Self.seenKey)
                withAnimation(BrightMapsTheme.Anim.spring) { isVisible = false }
            }
            .accessibilityHint("Tap to dismiss")
        }
    }
}
