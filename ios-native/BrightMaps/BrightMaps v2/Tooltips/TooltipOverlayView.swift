import SwiftUI

/// Dimmed full-screen coach mark that spotlights a real element (`targetFrame`,
/// in global coordinates) and shows an explanatory card placed on whichever side
/// of the spotlight has room. Rendered full-screen ignoring safe area, so global
/// frames map directly to its coordinate space.
struct TooltipOverlayView: View {
    let step: TooltipStep
    let targetFrame: CGRect
    let stepIndex: Int
    let stepCount: Int
    let isLast: Bool
    let onSkip: () -> Void
    let onNext: () -> Void

    private let cardWidth: CGFloat = 270
    private let spotlightPadding: CGFloat = 10
    private let cardGap: CGFloat = 14

    private var hasTarget: Bool { targetFrame.width > 1 && targetFrame.height > 1 }

    var body: some View {
        GeometryReader { proxy in
            let screen = CGRect(origin: .zero, size: proxy.size)
            ZStack {
                dimming(screen: screen)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                if hasTarget {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
                        .frame(width: spotlight.width, height: spotlight.height)
                        .position(x: spotlight.midX, y: spotlight.midY)
                        .allowsHitTesting(false)
                }

                tooltipCard
                    .frame(width: cardWidth)
                    .position(cardPosition(in: screen))
            }
        }
        .ignoresSafeArea()
    }

    private var spotlight: CGRect {
        targetFrame.insetBy(dx: -spotlightPadding, dy: -spotlightPadding)
    }

    private func dimming(screen: CGRect) -> some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.58)))
            guard hasTarget else { return }
            context.blendMode = .destinationOut
            context.fill(Path(roundedRect: spotlight, cornerRadius: 14), with: .color(.black))
        }
        .compositingGroup()
    }

    private var tooltipCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(stepIndex + 1) of \(stepCount)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
                    .tracking(0.6)
                Spacer()
                Button("Skip tour", action: onSkip)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }

            Text(step.title)
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(Color.bmText)
            Text(step.body)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.bmTextSecond)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onNext) {
                Text(isLast ? "Got it" : "Next")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(Color.bmGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.bmBorder, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
    }

    /// Place the card below the spotlight when the target sits in the top ~55%
    /// of the screen, otherwise above it. Always clamped on-screen.
    private func cardPosition(in screen: CGRect) -> CGPoint {
        guard hasTarget else {
            return CGPoint(x: screen.midX, y: screen.midY)
        }

        let estimatedCardHeight: CGFloat = 168
        let topInset: CGFloat = 60
        let bottomInset: CGFloat = 44
        let placeBelow = spotlight.midY < screen.height * 0.55

        let y: CGFloat
        if placeBelow {
            y = min(spotlight.maxY + cardGap + estimatedCardHeight / 2,
                    screen.height - bottomInset - estimatedCardHeight / 2)
        } else {
            y = max(spotlight.minY - cardGap - estimatedCardHeight / 2,
                    topInset + estimatedCardHeight / 2)
        }

        let halfCard = cardWidth / 2 + 12
        let x = min(max(screen.midX, halfCard), screen.width - halfCard)
        return CGPoint(x: x, y: y)
    }
}
