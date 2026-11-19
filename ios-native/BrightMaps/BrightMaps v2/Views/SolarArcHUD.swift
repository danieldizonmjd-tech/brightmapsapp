import SwiftUI
import Combine
import CoreLocation

// MARK: - SolarArcHUD
/// Floating heads-up display showing the sun's current arc and shadow direction.
/// Hides when a route is not active (opacity + blur transition).
struct SolarArcHUD: View {

    var latitude: Double
    var longitude: Double
    var date: Date = Date()

    @State private var sunPosition: SolarPosition = .zero
    @State private var shadowAngleDeg: Double = 0
    @State private var isVisible: Bool = true
    @State private var showGoldenHour: Bool = false

    private let updateTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: Spacing.xs) {
            arcCanvas
            if showGoldenHour {
                goldenHourBadge
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Radius.pill, style: .continuous))
        .opacity(isVisible ? 1 : 0)
        .blur(radius: isVisible ? 0 : 8)
        .animation(BrightMapsTheme.Anim.spring, value: isVisible)
        .animation(BrightMapsTheme.Anim.spring, value: showGoldenHour)
        .onAppear { recalculate() }
        .onReceive(updateTimer) { _ in recalculate() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    // MARK: - Arc Canvas

    private var arcCanvas: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height
            let r  = min(cx, cy) - 4

            // Horizon line
            var horizon = Path()
            horizon.move(to: CGPoint(x: cx - r, y: cy))
            horizon.addLine(to: CGPoint(x: cx + r, y: cy))
            ctx.stroke(horizon, with: .color(.gray.opacity(0.25)), lineWidth: 1)

            // Arc track (upper semicircle)
            var track = Path()
            track.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                         startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(track, with: .color(.gray.opacity(0.12)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [4, 4]))

            // Sun dot position along the arc
            // azimuth 90°=East → 0% of arc; 180°=South → 50%; 270°=West → 100%
            let azimuthFraction = ((sunPosition.azimuth - 90).truncatingRemainder(dividingBy: 360)) / 180.0
            let clampedFrac = max(0, min(1, azimuthFraction))
            let sunAngle = 180.0 - clampedFrac * 180.0   // map to semicircle degrees
            let radians  = sunAngle * .pi / 180.0
            let sunX = cx + r * cos(radians)
            let sunY = cy - r * abs(sin(radians)) * CGFloat(sunPosition.elevation / 90.0)

            // Shadow cone
            let coneLen: CGFloat = 22
            let shadowRad = (shadowAngleDeg + 180).truncatingRemainder(dividingBy: 360) * .pi / 180
            let shadowEnd = CGPoint(x: sunX + coneLen * cos(shadowRad),
                                    y: sunY + coneLen * sin(shadowRad))
            var cone = Path()
            cone.move(to: CGPoint(x: sunX, y: sunY))
            cone.addLine(to: shadowEnd)
            ctx.stroke(cone, with: .color(.black.opacity(0.4)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round))

            // Sun orb
            let sunColor: GraphicsContext.Shading = sunPosition.elevation > 0
                ? .color(Color.brightAmber)
                : .color(Color.slateBlue)
            ctx.fill(Path(ellipseIn: CGRect(x: sunX - 7, y: sunY - 7, width: 14, height: 14)), with: sunColor)
            ctx.stroke(Path(ellipseIn: CGRect(x: sunX - 7, y: sunY - 7, width: 14, height: 14)),
                       with: .color(.white.opacity(0.5)), lineWidth: 1.5)
        }
        .frame(width: 120, height: 60)
    }

    // MARK: - Golden Hour Badge

    private var goldenHourBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "sun.horizon.fill")
                .font(.brightTiny)
                .foregroundStyle(Color.brightAmber)
            Text("Golden Hour")
                .font(.brightNano.weight(.semibold))
                .foregroundStyle(Color.brightAmber)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.brightAmber.opacity(0.15), in: Capsule())
    }

    // MARK: - Solar Calculations

    private func recalculate() {
        let pos = SolarPosition.calculate(latitude: latitude, longitude: longitude, date: date)
        withAnimation(BrightMapsTheme.Anim.spring) {
            sunPosition  = pos
            shadowAngleDeg = pos.azimuth + 180
        }

        // Golden hour: within 30 minutes of sunset
        let sunsetDate = SolarPosition.sunsetDate(latitude: latitude, longitude: longitude, date: date)
        if let sunset = sunsetDate {
            let minsToSunset = sunset.timeIntervalSinceNow / 60
            showGoldenHour = minsToSunset > 0 && minsToSunset <= 30
        }
    }

    private var accessibilityDescription: String {
        let elev = Int(sunPosition.elevation)
        let az   = Int(sunPosition.azimuth)
        return "Sun at \(elev)° elevation, \(az)° azimuth"
            + (showGoldenHour ? ". Golden hour in progress." : "")
    }
}

// MARK: - SolarPosition
/// Solar geometry — hour angle + declination → elevation + azimuth.
struct SolarPosition {
    var elevation: Double   // degrees above horizon
    var azimuth:   Double   // degrees clockwise from North

    static let zero = SolarPosition(elevation: 0, azimuth: 180)

    // Meeus "Astronomical Algorithms" simplified for on-device use.
    static func calculate(latitude: Double, longitude: Double, date: Date) -> SolarPosition {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC")!

        let y  = Double(utcCal.component(.year,   from: date))
        let mo = Double(utcCal.component(.month,  from: date))
        let d  = Double(utcCal.component(.day,    from: date))
        let h  = Double(utcCal.component(.hour,   from: date))
        let mi = Double(utcCal.component(.minute, from: date))

        let utH = h + mi / 60.0

        // Julian day number
        let A = floor((14 - mo) / 12)
        let Y = y + 4800 - A
        let M = mo + 12 * A - 3
        let jd = d + floor((153 * M + 2) / 5) + 365 * Y
               + floor(Y / 4) - floor(Y / 100) + floor(Y / 400) - 32045
               + (utH - 12) / 24.0

        let n  = jd - 2451545.0   // days since J2000
        let L  = (280.46 + 0.9856474 * n).truncatingRemainder(dividingBy: 360) // mean longitude
        let g  = (357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360) // mean anomaly

        let radG = g * .pi / 180
        let lam  = L + 1.915 * sin(radG) + 0.02 * sin(2 * radG)  // ecliptic longitude
        let eps  = 23.439 - 0.0000004 * n                          // obliquity

        let radL   = lam * .pi / 180
        let radEps = eps * .pi / 180

        // Right ascension and declination
        let sinDec = sin(radEps) * sin(radL)
        let dec    = asin(sinDec) * 180 / .pi   // declination degrees

        // Greenwich Mean Sidereal Time → Hour Angle
        let gmst   = 6.697375 + 0.0657098242 * n + utH
        let lst    = gmst + longitude / 15.0
        let ra     = atan2(cos(radEps) * sin(radL), cos(radL)) * 180 / .pi
        let ha     = (lst * 15 - ra).truncatingRemainder(dividingBy: 360)

        let radLat = latitude * .pi / 180
        let radDec = dec * .pi / 180
        let radHA  = ha * .pi / 180

        // Elevation
        let sinEl = sin(radLat) * sin(radDec) + cos(radLat) * cos(radDec) * cos(radHA)
        let elev  = asin(sinEl) * 180 / .pi

        // Azimuth (N=0, clockwise)
        let cosAz = (sin(radDec) - sin(radLat) * sinEl) / (cos(radLat) * cos(asin(sinEl)))
        var az    = acos(max(-1, min(1, cosAz))) * 180 / .pi
        if sin(radHA) > 0 { az = 360 - az }

        return SolarPosition(elevation: elev, azimuth: az)
    }

    static func sunsetDate(latitude: Double, longitude: Double, date: Date) -> Date? {
        // Binary-search sunset: find when elevation crosses 0 from positive to negative.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) else { return nil }

        var lo: TimeInterval = 0
        var hi: TimeInterval = 43200  // 12h window after noon
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            let candidate = noon.addingTimeInterval(mid)
            let pos = calculate(latitude: latitude, longitude: longitude, date: candidate)
            if pos.elevation > 0 { lo = mid } else { hi = mid }
        }
        return noon.addingTimeInterval((lo + hi) / 2)
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.sheetBackground.ignoresSafeArea()
        SolarArcHUD(latitude: 33.749, longitude: -84.388)
    }
}
