import SwiftUI

// MARK: - UV Advisory Logic

struct UVAdvisory {
    let uvIndex: Double
    let shadeScore: Double  // 0–100; high shade softens recommendation

    // UV level thresholds
    enum Level: Int {
        case low       // 0–2
        case moderate  // 3–5
        case high      // 6–7
        case veryHigh  // 8–10
        case extreme   // 11+

        init(_ uv: Double) {
            switch uv {
            case 0..<3:  self = .low
            case 3..<6:  self = .moderate
            case 6..<8:  self = .high
            case 8..<11: self = .veryHigh
            default:     self = .extreme
            }
        }

        var label: String {
            switch self {
            case .low:      return "Low UV"
            case .moderate: return "Moderate UV"
            case .high:     return "High UV"
            case .veryHigh: return "Very High UV"
            case .extreme:  return "Extreme UV"
            }
        }

        var icon: String {
            switch self {
            case .low:      return "sun.min.fill"
            case .moderate: return "sun.max.fill"
            case .high:     return "sun.max.trianglebadge.exclamationmark.fill"
            case .veryHigh: return "sun.max.trianglebadge.exclamationmark.fill"
            case .extreme:  return "exclamationmark.triangle.fill"
            }
        }

        var color: Color {
            switch self {
            case .low:      return .safeGreen
            case .moderate: return .brightAmber
            case .high:     return .uvOrange
            case .veryHigh: return .dangerRed
            case .extreme:  return .uvViolet
            }
        }
    }

    var level: Level { Level(uvIndex) }
    var isActionable: Bool { uvIndex >= 3 }

    // Whether heavy shade meaningfully reduces UV risk
    private var isWellShaded: Bool { shadeScore >= 65 }

    var primaryAdvice: String {
        switch level {
        case .low:
            return "No sunscreen needed"
        case .moderate:
            return isWellShaded
                ? "Mostly shaded — SPF optional"
                : "Consider SPF for longer walks"
        case .high:
            return isWellShaded
                ? "Shaded route — SPF recommended"
                : "SPF and a hat recommended"
        case .veryHigh:
            return "SPF 50+ required — limit midday exposure"
        case .extreme:
            return "Extreme UV — apply SPF 50+ and cover up"
        }
    }

    var shortAdvice: String {
        switch level {
        case .low:      return "No protection needed"
        case .moderate: return "SPF optional"
        case .high:     return "SPF recommended"
        case .veryHigh: return "SPF 50+ — very high UV"
        case .extreme:  return "SPF 50+ — extreme UV"
        }
    }

    /// Extra note about shade coverage impact
    var shadeNote: String? {
        guard isActionable else { return nil }
        if shadeScore >= 75 {
            return "Route is \(Int(shadeScore))% shaded — UV exposure reduced"
        } else if shadeScore >= 50 {
            return "\(Int(shadeScore))% shaded — some protection from trees"
        } else if shadeScore < 30 && level.rawValue >= Level.high.rawValue {
            return "Low shade route — reapply every 2 hours"
        }
        return nil
    }
}

// MARK: - UVAdvisoryBanner (navigation overlay)

/// Compact pill shown during walking/cycling navigation when UV is moderate or above.
/// Positioned below the ComfortHUD, auto-dismissable.
struct UVAdvisoryBanner: View {
    let advisory: UVAdvisory
    @State private var isDismissed = false
    @State private var isExpanded = false

    var body: some View {
        if !isDismissed && advisory.isActionable {
            Group {
                if isExpanded {
                    expandedCard
                } else {
                    compactPill
                }
            }
            .transition(.scale(scale: 0.85).combined(with: .opacity))
            .animation(.spring(response: 0.35, dampingFraction: 0.78), value: isExpanded)
        }
    }

    // MARK: - Compact pill

    private var compactPill: some View {
        HStack(spacing: 7) {
            Image(systemName: advisory.level.icon)
                .font(.brightSmall.weight(.semibold))
                .foregroundStyle(advisory.level.color)
                .accessibilityHidden(true)

            Text("UV \(Int(advisory.uvIndex))  ·  \(advisory.shortAdvice)")
                .font(.brightSmall)
                .foregroundStyle(Color.labelPrimary)

            Spacer(minLength: 0)

            Button { isDismissed = true } label: {
                Image(systemName: "xmark")
                    .font(.brightTiny.weight(.bold))
                    .foregroundStyle(Color.labelTertiary)
                    .frame(width: IconSize.sm, height: IconSize.sm)
            }
            .accessibilityLabel("Dismiss UV advisory")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(advisory.level.color.opacity(0.4), lineWidth: 1)
                )
        )
        .shadow(color: advisory.level.color.opacity(0.2), radius: 8, x: 0, y: 3)
        .onTapGesture { withAnimation { isExpanded = true } }
    }

    // MARK: - Expanded card

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(advisory.level.color.opacity(0.15))
                        .frame(width: IconSize.lg, height: IconSize.lg)
                    Image(systemName: advisory.level.icon)
                        .font(.brightSubhead.weight(.semibold))
                        .foregroundStyle(advisory.level.color)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(advisory.level.label)
                            .font(.brightLabel.weight(.bold))
                            .foregroundStyle(advisory.level.color)
                        Text("UV \(Int(advisory.uvIndex))")
                            .font(.brightSmall.weight(.semibold))
                            .foregroundStyle(Color.labelSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(advisory.level.color.opacity(0.12), in: Capsule())
                    }
                    Text(advisory.primaryAdvice)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelPrimary)
                }

                Spacer()

                Button {
                    withAnimation { isExpanded = false }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.brightMicro.weight(.bold))
                        .foregroundStyle(Color.labelTertiary)
                        .frame(width: IconSize.md, height: IconSize.md)
                        .background(Color.labelTertiary.opacity(0.1), in: Circle())
                }
                .accessibilityLabel("Collapse UV advisory")
            }

            // Shade note
            if let note = advisory.shadeNote {
                HStack(spacing: 6) {
                    Image(systemName: "tree.fill")
                        .font(.brightMicro)
                        .foregroundStyle(Color.safeGreen)
                        .accessibilityHidden(true)
                    Text(note)
                        .font(.brightSmall)
                        .foregroundStyle(Color.labelSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.safeGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            // SPF guide
            SPFGuideRow(uvIndex: advisory.uvIndex)

            Button {
                isDismissed = true
            } label: {
                Text("Got it")
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(advisory.level.color)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(advisory.level.color.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.sm))
            }
        }
        .padding(Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .stroke(advisory.level.color.opacity(0.3), lineWidth: 1)
                )
        )
        .shadow(color: advisory.level.color.opacity(0.2), radius: 12, x: 0, y: 4)
    }
}

// MARK: - UVRouteCallout (route preview inline card)

/// Shown in RoutePreviewView above route cards when walking and UV is moderate+.
/// Gives the user sunscreen advice before they start.
struct UVRouteCallout: View {
    let advisory: UVAdvisory
    @State private var isDismissed = false

    var body: some View {
        if !isDismissed && advisory.isActionable {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(advisory.level.color.opacity(0.15))
                        .frame(width: IconSize.button, height: IconSize.button)
                    Image(systemName: advisory.level.icon)
                        .font(.brightSubhead.weight(.semibold))
                        .foregroundStyle(advisory.level.color)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(advisory.level.label)
                            .font(.brightCaption.weight(.bold))
                            .foregroundStyle(advisory.level.color)
                        Text("UV \(Int(advisory.uvIndex))")
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelTertiary)
                    }
                    Text(advisory.primaryAdvice)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let note = advisory.shadeNote {
                        Text(note)
                            .font(.brightMicro)
                            .foregroundStyle(Color.safeGreen)
                            .padding(.top, 1)
                    }
                }

                Spacer()

                Button { withAnimation { isDismissed = true } } label: {
                    Image(systemName: "xmark")
                        .font(.brightTiny.weight(.bold))
                        .foregroundStyle(Color.labelTertiary)
                        .frame(width: IconSize.sm, height: IconSize.sm)
                        .background(Color.labelTertiary.opacity(0.1), in: Circle())
                }
                .accessibilityLabel("Dismiss UV callout")
            }
            .padding(Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(advisory.level.color.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                            .stroke(advisory.level.color.opacity(0.3), lineWidth: 1)
                    )
            )
            .transition(.move(edge: .top).combined(with: .opacity))
            .padding(.horizontal, Spacing.md)
            .padding(.top, 4)
        }
    }
}

// MARK: - SPF Guide Row

private struct SPFGuideRow: View {
    let uvIndex: Double

    private struct SPFTier {
        let range: String
        let spf: String
        let isActive: Bool
    }

    private var tiers: [SPFTier] {
        [
            SPFTier(range: "3–5", spf: "SPF 15", isActive: uvIndex >= 3 && uvIndex < 6),
            SPFTier(range: "6–7", spf: "SPF 30", isActive: uvIndex >= 6 && uvIndex < 8),
            SPFTier(range: "8+",  spf: "SPF 50", isActive: uvIndex >= 8),
        ]
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tiers, id: \.range) { tier in
                VStack(spacing: 3) {
                    Text(tier.spf)
                        .font(.brightMicro.weight(.bold))
                        .foregroundStyle(tier.isActive ? .white : Color.labelTertiary)
                    Text("UV \(tier.range)")
                        .font(.brightNano)
                        .foregroundStyle(tier.isActive ? .white.opacity(0.8) : Color.labelTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    tier.isActive
                        ? UVAdvisory(uvIndex: uvIndex, shadeScore: 50).level.color
                        : Color.labelTertiary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8)
                )
            }
        }
    }
}

// MARK: - Preview

#Preview("Navigation Banner") {
    VStack(spacing: 16) {
        UVAdvisoryBanner(advisory: UVAdvisory(uvIndex: 4, shadeScore: 55))
        UVAdvisoryBanner(advisory: UVAdvisory(uvIndex: 7, shadeScore: 30))
        UVAdvisoryBanner(advisory: UVAdvisory(uvIndex: 10, shadeScore: 20))
        UVAdvisoryBanner(advisory: UVAdvisory(uvIndex: 12, shadeScore: 15))
    }
    .padding()
    .background(Color.gray.opacity(0.2))
}

#Preview("Route Callout") {
    VStack(spacing: 8) {
        UVRouteCallout(advisory: UVAdvisory(uvIndex: 6, shadeScore: 70))
        UVRouteCallout(advisory: UVAdvisory(uvIndex: 9, shadeScore: 25))
    }
    .padding(.vertical)
    .background(Color.cardBackground)
}
