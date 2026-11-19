import SwiftUI

// MARK: - BrightMapsTheme
/// Centralised namespace for animation presets, gradient recipes, and layer IDs.
/// Color/Font/Spacing/Radius/IconSize tokens live in their own extension files —
/// import them directly. This file adds the higher-order compositions.
enum BrightMapsTheme {

    // MARK: - Animation Presets
    enum Anim {
        /// Standard UI interaction spring (buttons, cards)
        static let spring       = Animation.spring(response: 0.35, dampingFraction: 0.80)
        /// Snappy press / micro-interaction
        static let snap         = Animation.spring(response: 0.22, dampingFraction: 0.70)
        /// Slow reveal for sheets / charts
        static let reveal       = Animation.spring(response: 0.55, dampingFraction: 0.85)
        /// Stagger base delay increment (multiply by index)
        static let staggerStep: Double = 0.06
        /// Slow ambient breathing for living surfaces.
        static let breathe      = Animation.easeInOut(duration: 3.2).repeatForever(autoreverses: true)
    }

    // MARK: - Gradient Recipes
    enum Gradient {
        /// Shade score arc: amber → light-green → forest-green
        static let shadeArc = [Color.brightAmber, Color.lightGreen, Color.forestGreen]

        /// Score bar gradient (low → high)
        static let scoreLowHigh = [Color.scoreBarLow, Color.scoreBarHigh]

        /// Hero background radial bleed
        static let heroBg: [Color] = [Color.radialBleed, Color.clear]

        /// BrightMaps solid brand surface palette.
        static let livingGlass = [
            Color.canopyGreen,
            Color.forestGreen,
            Color.safeGreen,
            Color.aquaBlue.opacity(0.42)
        ]

        /// Route comfort energy palette.
        static let comfortHeat = [
            Color.signalRed,
            Color.brightAmber,
            Color.electricGreen,
            Color.pulseBlue
        ]

        /// Composite gauge segments in draw order
        static let compositeArc: [(color: Color, label: String)] = [
            (.skyBlue,    "Shade"),
            (.safeGreen,  "AQI"),
            (.brightAmber,"Weather"),
            (.sageGreen,  "Safety"),
            (.forestGreen, "Elevation")
        ]
    }

    // MARK: - Map Layer IDs
    enum LayerID {
        static let shade      = "shade"
        static let aqi        = "aqi"
        static let crime      = "crime"
        static let bike       = "bike"
        static let weather    = "weather"
        static let safety     = "safety"
        static let solar      = "solar"
        static let comfort    = "comfort"
    }

    // MARK: - Shimmer
    struct Shimmer {
        static let duration: Double   = 1.4
        static let delay: Double      = 0.3
        static let angle: Angle       = .degrees(20)
        static let highlight          = Color.white.opacity(0.55)
    }

    // MARK: - Score Thresholds
    enum ScoreThreshold {
        static let excellent: Float   = 0.80
        static let good: Float        = 0.60
        static let moderate: Float    = 0.40
        static let fair: Float        = 0.25
    }
}

// MARK: - ShimmerModifier
/// Applies a repeating shimmer sweep — use for loading/coming-soon states.
struct ShimmerModifier: ViewModifier {
    @State private var pulseOpacity: CGFloat = 0.42

    func body(content: Content) -> some View {
        content
            .opacity(pulseOpacity)
            .onAppear {
                withAnimation(
                    .easeInOut(duration: BrightMapsTheme.Shimmer.duration)
                    .repeatForever(autoreverses: true)
                    .delay(BrightMapsTheme.Shimmer.delay)
                ) {
                    pulseOpacity = 0.92
                }
            }
    }
}

extension View {
    func shimmer() -> some View {
        modifier(ShimmerModifier())
    }

    /// Applies a transform only when condition is true.
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}

// MARK: - PulseModifier
/// Adds a repeating scale+opacity pulse — used for recommended-card glow.
struct PulseModifier: ViewModifier {
    var color: Color
    var radius: CGFloat

    func body(content: Content) -> some View {
        content
            .shadow(
                color: color.opacity(0.18),
                radius: radius * 0.55
            )
    }
}

extension View {
    func recommendedGlow(color: Color = .forestGreen, radius: CGFloat = 18) -> some View {
        modifier(PulseModifier(color: color, radius: radius))
    }
}

// MARK: - Brand Solid Surface
private struct BrandGlassModifier: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color
    var depth: Double
    var borderOpacity: Double

    func body(content: Content) -> some View {
        let isDarkSurface = depth >= 0.18
        let base = isDarkSurface ? Color.canopyGreen : Color.cardBackground
        let borderColor = isDarkSurface ? Color.white.opacity(0.18) : tint.opacity(0.20)

        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(base)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint.opacity(isDarkSurface ? 0.10 : 0.04))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(isDarkSurface ? 0.14 : 0.08), radius: isDarkSurface ? 10 : 8, x: 0, y: isDarkSurface ? 5 : 3)
    }
}

extension View {
    func brightGlass(
        cornerRadius: CGFloat = 28,
        tint: Color = .forestGreen,
        depth: Double = 0.18,
        borderOpacity: Double = 0.58
    ) -> some View {
        modifier(BrandGlassModifier(cornerRadius: cornerRadius, tint: tint, depth: depth, borderOpacity: borderOpacity))
    }
}

// MARK: - Logo Mark
struct BrightMapsLogoMark: View {
    var size: CGFloat = 54
    var glow: Bool = true

    var body: some View {
        Image("BrightMapsLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .shadow(color: Color.electricGreen.opacity(glow ? 0.18 : 0), radius: 8, x: 0, y: 4)
            .shadow(color: Color.black.opacity(0.16), radius: 5, x: 0, y: 3)
    }
}

struct FourPointStar: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let innerX = rect.width * 0.18
        let innerY = rect.height * 0.18

        var path = Path()
        path.move(to: CGPoint(x: center.x, y: rect.minY))
        path.addLine(to: CGPoint(x: center.x + innerX, y: center.y - innerY))
        path.addLine(to: CGPoint(x: rect.maxX, y: center.y))
        path.addLine(to: CGPoint(x: center.x + innerX, y: center.y + innerY))
        path.addLine(to: CGPoint(x: center.x, y: rect.maxY))
        path.addLine(to: CGPoint(x: center.x - innerX, y: center.y + innerY))
        path.addLine(to: CGPoint(x: rect.minX, y: center.y))
        path.addLine(to: CGPoint(x: center.x - innerX, y: center.y - innerY))
        path.closeSubpath()
        return path
    }
}

struct PurpleUpgradeStar: View {
    var size: CGFloat = 20

    var body: some View {
        FourPointStar()
            .fill(
                LinearGradient(
                    colors: [
                        Color(hex: "F7D7FF"),
                        Color(hex: "B56CFF"),
                        Color(hex: "6837F0")
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                FourPointStar()
                    .stroke(Color.white.opacity(0.58), lineWidth: max(0.8, size * 0.045))
            )
            .shadow(color: Color(hex: "9E5CFF").opacity(0.42), radius: size * 0.28, x: 0, y: size * 0.08)
            .frame(width: size, height: size)
    }
}
