import SwiftUI

// MARK: - AlertBannerView
/// Slides in from the top edge when a comfort alert fires during navigation.

struct AlertBannerView: View {
    let alert: NavComfortAlert
    let onReroute: (() -> Void)?
    let onDismiss: () -> Void

    @State private var isVisible = false
    @State private var dragOffset: CGFloat = 0

    private var severityBackground: Color {
        switch alert.severity {
        case .info:     return Color.skyBlue.opacity(0.85)
        case .warning:  return Color.warningAmber.opacity(0.9)
        case .critical: return Color.dangerRed.opacity(0.9)
        }
    }

    private var alertIcon: String {
        switch alert.type {
        case .aqiSpike:              return "wind.snow"
        case .noiseZone:             return "speaker.wave.3.fill"
        case .shadeGap:              return "sun.max.fill"
        case .heatZone:              return "thermometer.sun.fill"
        case .betterRoute:           return "arrow.triangle.branch"
        default:                     return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isVisible {
                bannerContent
                    .offset(y: min(0, dragOffset))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                if value.translation.height < 0 {
                                    dragOffset = value.translation.height
                                }
                            }
                            .onEnded { value in
                                if value.translation.height < -40 {
                                    withAnimation(.spring(response: 0.4)) {
                                        onDismiss()
                                    }
                                } else {
                                    withAnimation(.spring(response: 0.35)) {
                                        dragOffset = 0
                                    }
                                }
                            }
                    )
                    .task {
                        guard alert.severity == .info else { return }
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        guard isVisible else { return }
                        withAnimation(.spring(response: 0.4)) {
                            onDismiss()
                        }
                    }
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                isVisible = true
            }
        }
    }

    // MARK: - Banner content

    private var bannerContent: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: alertIcon)
                .font(.brightHeadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: IconSize.lg)
                .accessibilityHidden(true)

            Text(alert.message)
                .font(.brightCaption)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let onReroute {
                Button(action: onReroute) {
                    Text("Reroute")
                        .font(.brightCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(severityBackground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.white)
                        .clipShape(Capsule())
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.4)) { onDismiss() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.brightSmall.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: IconSize.md, height: IconSize.md)
                        .background(Color.white.opacity(0.25))
                        .clipShape(Circle())
                }
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 64)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Color.cardBackground)
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(severityBackground)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.sm)
        .shadow(color: ShadowToken.float.color, radius: 12, x: 0, y: 4)
    }
}

#Preview {
    let alert = NavComfortAlert(
        alertId: "preview-1",
        type: .shadeGap,
        severity: .warning,
        message: "Exposed section ahead — 3 minutes in direct sun.",
        segmentIdsAffected: [],
        suggestedAction: "reroute",
        createdAt: nil
    )
    return ZStack(alignment: .top) {
        Color.sheetBackground.ignoresSafeArea()
        AlertBannerView(
            alert: alert,
            onReroute: {},
            onDismiss: {}
        )
    }
}
