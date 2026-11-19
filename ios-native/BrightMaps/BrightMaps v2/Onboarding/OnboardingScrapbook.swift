import SwiftUI

/// Deterministic PRNG so torn-paper edges are jagged but stable across re-renders
/// (a `Double.random` redrawn every frame would look like flickering static).
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

/// A torn/deckled-edge rectangle, like a photo hand-torn out of a scrapbook page.
/// The jaggedness is seeded per instance so the same photo card always tears the same way.
struct TornEdgeShape: Shape {
    var seed: Int
    var jaggedness: CGFloat = 5
    var segmentsPerEdge: Int = 7

    func path(in rect: CGRect) -> Path {
        var rng = SeededGenerator(seed: seed)
        let corners = [
            rect.origin,
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]

        var points: [CGPoint] = []
        for i in 0..<4 {
            let start = corners[i]
            let end = corners[(i + 1) % 4]
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = max(sqrt(dx * dx + dy * dy), 1)
            let nx = -dy / length
            let ny = dx / length

            for s in 0..<segmentsPerEdge {
                let t = CGFloat(s) / CGFloat(segmentsPerEdge)
                let base = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
                let jitter = (s == 0) ? 0 : CGFloat.random(in: -jaggedness...jaggedness, using: &rng)
                points.append(CGPoint(x: base.x + nx * jitter, y: base.y + ny * jitter))
            }
        }

        var path = Path()
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }
}

/// A photo torn out and pasted onto the page: jagged ivory mat behind a clipped image,
/// slightly rotated, with a soft drop shadow — the same layered-cutout language as the
/// BrightMaps pin/globe mark.
struct TornPhotoCard: View {
    let imageName: String
    var width: CGFloat = 220
    var height: CGFloat = 160
    var rotation: Double = -3
    var seed: Int = 1

    var body: some View {
        ZStack {
            TornEdgeShape(seed: seed, jaggedness: 6)
                .fill(Color.warmIvory)
                .frame(width: width + 12, height: height + 12)

            Image(imageName)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(TornEdgeShape(seed: seed, jaggedness: 5))
        }
        .rotationEffect(.degrees(rotation))
        .shadow(color: .black.opacity(0.32), radius: 12, x: 0, y: 7)
        .accessibilityHidden(true)
    }
}

/// Textured, torn-paper backdrop shared by every onboarding step. Same ambient drifting
/// glow as the original OnboardingBackdrop, plus a faint paper-grain wash so the whole
/// flow reads as pages in a journal rather than a flat gradient screen.
struct ScrapbookBackdrop: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            Color.brightMapsForest

            GeometryReader { proxy in
                Image("OnboardingPaperTexture")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .opacity(0.10)
                    .blendMode(.overlay)
                    .clipped()
            }

            Circle()
                .fill(Color.brightMapsAmber.opacity(0.16))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: drift ? 120 : 70, y: drift ? -300 : -260)

            Circle()
                .fill(Color.shadeTree.opacity(0.22))
                .frame(width: 280, height: 280)
                .blur(radius: 80)
                .offset(x: drift ? -130 : -80, y: drift ? 360 : 320)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.breathe) {
                drift = true
            }
        }
    }
}

/// Tosses content onto the page: scales up from slightly small, un-tilts from a small
/// rotation, and rises into place. Used for "pasted" elements (photos, stickers) where
/// a plain fade+rise would read as flat rather than placed.
private struct ScrapbookEntranceModifier: ViewModifier {
    let index: Int
    var tiltDegrees: Double = 6
    @State private var revealed = false

    private var startTilt: Double {
        index.isMultiple(of: 2) ? -tiltDegrees : tiltDegrees
    }

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .scaleEffect(revealed ? 1 : 0.82)
            .rotationEffect(.degrees(revealed ? 0 : startTilt))
            .offset(y: revealed ? 0 : 20)
            .onAppear {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.68).delay(Double(index) * 0.1)) {
                    revealed = true
                }
            }
    }
}

extension View {
    /// Entrance for "pasted" scrapbook elements — see `ScrapbookEntranceModifier`.
    func scrapbookEntrance(_ index: Int, tiltDegrees: Double = 6) -> some View {
        modifier(ScrapbookEntranceModifier(index: index, tiltDegrees: tiltDegrees))
    }
}

// MARK: - Hand-drawn doodle accents

/// A circle with a small overshoot tail at the close, like a pen circling something
/// by hand rather than a perfect geometric ring. Internal (not private) so views that
/// render into an `ImageRenderer` snapshot — where `.onAppear` animations never get a
/// chance to run — can stroke it directly at full length instead of via `HandDrawnCircle`.
struct SketchyCircleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        path.addArc(center: center, radius: radius, startAngle: .degrees(-10), endAngle: .degrees(368), clockwise: false)
        return path
    }
}

/// A gentle hand-drawn wave, used as an underline accent beneath a headline word.
/// Internal for the same reason as `SketchyCircleShape` — snapshot renders need the
/// raw shape, not the self-animating `HandDrawnUnderline` wrapper.
struct SketchyUnderlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY * 0.75))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.35),
            control1: CGPoint(x: rect.width * 0.32, y: rect.minY),
            control2: CGPoint(x: rect.width * 0.68, y: rect.maxY)
        )
        return path
    }
}

/// Hand-drawn circle doodle that draws itself on with a trim animation.
struct HandDrawnCircle: View {
    var color: Color = .brightMapsAmber
    var lineWidth: CGFloat = 3
    var delay: Double = 0.3
    @State private var progress: CGFloat = 0

    var body: some View {
        SketchyCircleShape()
            .trim(from: 0, to: progress)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).delay(delay)) {
                    progress = 1
                }
            }
    }
}

/// Hand-drawn underline doodle that draws itself on with a trim animation.
struct HandDrawnUnderline: View {
    var color: Color = .brightMapsAmber
    var lineWidth: CGFloat = 3
    var delay: Double = 0.3
    @State private var progress: CGFloat = 0

    var body: some View {
        SketchyUnderlineShape()
            .trim(from: 0, to: progress)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.6).delay(delay)) {
                    progress = 1
                }
            }
    }
}
