import SwiftUI
import MapKit

// MARK: - AQI Color Scale
/// Interpolates between EPA 6-stop AQI color scale for tile rendering.
enum AQIColorScale {
    // AQI breakpoints: 0, 50, 100, 150, 200, 300+
    private static let stops: [(aqi: Double, color: UIColor)] = [
        (0,   UIColor(hex: "#00E400")),  // Good
        (50,  UIColor(hex: "#FFFF00")),  // Moderate
        (100, UIColor(hex: "#FF7E00")),  // Unhealthy for Sensitive Groups
        (150, UIColor(hex: "#FF0000")),  // Unhealthy
        (200, UIColor(hex: "#8F3F97")),  // Very Unhealthy
        (300, UIColor(hex: "#7E0023"))   // Hazardous
    ]

    static func color(for aqi: Double) -> UIColor {
        let clamped = max(0, min(300, aqi))
        for i in 0..<stops.count - 1 {
            let lo = stops[i], hi = stops[i + 1]
            if clamped >= lo.aqi && clamped <= hi.aqi {
                let t = CGFloat((clamped - lo.aqi) / (hi.aqi - lo.aqi))
                return lerp(lo.color, hi.color, t: t)
            }
        }
        return stops.last!.color
    }

    private static func lerp(_ a: UIColor, _ b: UIColor, t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2-r1)*t, green: g1 + (g2-g1)*t,
                       blue: b1 + (b2-b1)*t, alpha: 0.45)
    }
}

// MARK: - AQIMapOverlay
/// MKTileOverlay that paints a simple AQI heat colour over the visible map region.
/// In production, tile URLs would come from the backend's comfort canvas endpoint.
/// Currently renders a solid colour tile based on the ambient AQI from WeatherData.
final class AQIMapOverlay: MKTileOverlay {

    var ambientAQI: Double = 42 {
        didSet { /* tiles auto-reload via coordinator */ }
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        // Stub: use an empty tile URL; rendering is done in the renderer below
        URL(string: "about:blank")!
    }
}

// MARK: - AQITileRenderer
final class AQITileRenderer: MKTileOverlayRenderer {

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in ctx: CGContext) {
        guard let overlay = self.overlay as? AQIMapOverlay else { return }
        let uiColor = AQIColorScale.color(for: overlay.ambientAQI)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)

        let drawRect = rect(for: mapRect)
        ctx.setFillColor(UIColor(red: r, green: g, blue: b, alpha: a).cgColor)
        ctx.fill([drawRect])
    }
}

// MARK: - AQIRouteBadge
/// Shows the route's average AQI vs ambient, with a simple delta indicator.
struct AQIRouteBadge: View {

    let routeAQI: Double    // 0 = cleanest air
    let ambientAQI: Double

    private var delta: Double { ambientAQI - routeAQI }
    private var aqiColor: Color {
        switch routeAQI {
        case 0..<50:   return .safeGreen
        case 50..<100: return .brightAmber
        case 100..<150: return .uvOrange
        default:       return .dangerRed
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "wind")
                .font(.brightTiny)
                .foregroundStyle(aqiColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("Air Quality")
                    .font(.brightNano)
                    .foregroundStyle(Color.labelTertiary)
                Text("AQI \(Int(routeAQI.rounded()))")
                    .font(.brightSmall.weight(.semibold))
                    .foregroundStyle(aqiColor)
            }

            if abs(delta) >= 3 {
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    Image(systemName: delta > 0 ? "arrow.down" : "arrow.up")
                        .font(.brightNano)
                    Text("\(Int(abs(delta).rounded())) vs route")
                        .font(.brightNano)
                }
                .foregroundStyle(delta > 0 ? Color.safeGreen : Color.dangerRed)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 6)
        .background(aqiColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Air quality: AQI \(Int(routeAQI.rounded()))")
    }
}

// MARK: - AQIAlertBanner
/// Slides in from top when AQI > 100 on the active route. Auto-dismisses after 8s.
struct AQIAlertBanner: View {

    let aqi: Double
    let onDismiss: () -> Void

    @State private var visible = false

    var body: some View {
        VStack(spacing: 0) {
            if visible {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.brightSubhead)
                        .foregroundStyle(bannerColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Unhealthy Air Ahead")
                            .font(.brightCaption.weight(.semibold))
                            .foregroundStyle(Color.labelPrimary)
                        Text("AQI \(Int(aqi.rounded())) — sensitive groups should limit exposure")
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelSecondary)
                    }

                    Spacer()

                    Button {
                        withAnimation(BrightMapsTheme.Anim.spring) { onDismiss() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.brightSmall)
                            .foregroundStyle(Color.labelSecondary)
                            .frame(width: IconSize.md, height: IconSize.md)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .background(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(bannerColor.opacity(0.4), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .shadow(color: ShadowToken.float.color, radius: 12, x: 0, y: 4)
                .padding(.horizontal, Spacing.md)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard visible else { return }
                    withAnimation(BrightMapsTheme.Anim.spring) { onDismiss() }
                }
            }
        }
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.spring) { visible = true }
        }
    }

    private var bannerColor: Color {
        aqi < 150 ? .uvOrange : .dangerRed
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 20) {
        AQIRouteBadge(routeAQI: 38, ambientAQI: 75)
        AQIRouteBadge(routeAQI: 115, ambientAQI: 90)
        AQIAlertBanner(aqi: 112, onDismiss: {})
    }
    .padding()
    .background(Color.sheetBackground)
}
