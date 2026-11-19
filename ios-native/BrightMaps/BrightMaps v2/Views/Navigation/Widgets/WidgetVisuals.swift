import SwiftUI

struct WidgetSmallLabel: View {
    let text: String
    var size: CGFloat = 9

    var body: some View {
        Text(text.uppercased())
            .font(.custom("Plus Jakarta Sans", size: size, relativeTo: .caption2).weight(.semibold))
            .foregroundStyle(Color(hex: "#DDEFE6").opacity(0.62))
            .tracking(0.65)
            .minimumScaleFactor(0.72)
    }
}

struct WidgetVerticalDivider: View {
    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.12))
            .frame(width: 0.5)
    }
}

func navWidgetComfortColor(_ score: Int) -> Color {
    switch score {
    case 75...: return Color(hex: "#5DCAA5")
    case 55..<75: return Color(hex: "#A8D5B0")
    case 35..<55: return Color(hex: "#F0C060")
    case 20..<35: return Color(hex: "#EF9080")
    default: return Color(hex: "#E24B4A")
    }
}

func shadeColor(for value: Double) -> Color {
    switch value {
    case 75...: return Color(hex: "#5DCAA5")
    case 40..<75: return Color(hex: "#A8D5B0")
    case 15..<40: return Color(hex: "#F0C060")
    default: return Color(hex: "#EF9080")
    }
}

func navWidgetAQICategory(for value: Int) -> LiveNavState.AQICategory {
    switch value {
    case ...50: return .good
    case 51...100: return .moderate
    case 101...150: return .sensitiveGroups
    case 151...200: return .unhealthy
    case 201...300: return .veryUnhealthy
    default: return .hazardous
    }
}

struct ShadeSegmentSparkline: View {
    let segments: [Double]
    var maxBars: Int = 8
    @State private var currentSegmentOpacity: Double = 1.0

    private var values: [Double] {
        let clipped = Array(segments.prefix(maxBars))
        guard !clipped.isEmpty else { return Array(repeating: 0, count: maxBars) }
        return clipped + Array(repeating: clipped.last ?? 0, count: max(0, maxBars - clipped.count))
    }

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(shadeColor(for: value))
                        .frame(
                            width: max(CGFloat(2), (geo.size.width - CGFloat(maxBars - 1) * 2) / CGFloat(maxBars)),
                            height: max(CGFloat(4), geo.size.height * CGFloat(min(100, max(0, value))) / 100)
                        )
                        .opacity(index == 0 ? currentSegmentOpacity : 1.0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                currentSegmentOpacity = 0.45
            }
        }
    }
}

struct ElevationProfileSparkline: View {
    let profile: [Double]
    var maxBars: Int = 8

    private var values: [Double] {
        let clipped = Array(profile.prefix(maxBars))
        guard !clipped.isEmpty else { return Array(repeating: 0, count: maxBars) }
        return clipped + Array(repeating: clipped.last ?? 0, count: max(0, maxBars - clipped.count))
    }

    var body: some View {
        GeometryReader { geo in
            let maxBarHeight = max(CGFloat(1), geo.size.height / 2 - 1)
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, rawValue in
                    let value = min(1, max(-1, rawValue))
                    let height = max(CGFloat(3), CGFloat(abs(value)) * maxBarHeight)
                    let isUphill = value >= 0
                    VStack(spacing: 0) {
                        if isUphill {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(elevationColor(value: value))
                                .frame(height: height)
                            Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
                            Spacer().frame(height: maxBarHeight)
                        } else {
                            Spacer().frame(height: maxBarHeight)
                            Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(elevationColor(value: value))
                                .frame(height: height)
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func elevationColor(value: Double) -> Color {
        let magnitude = abs(value)
        if value > 0 {
            return magnitude > 0.6 ? Color(hex: "#EF9080") : magnitude > 0.3 ? Color(hex: "#F0C060") : Color(hex: "#A8D5B0")
        }
        return Color(hex: "#7CE0D8")
    }
}

struct SpeedHistorySparkline: View {
    let values: [Double]
    var maxPoints: Int = 6

    var body: some View {
        GeometryReader { geo in
            let clipped = Array(values.suffix(maxPoints))
            let samples = clipped.isEmpty ? Array(repeating: 0.0, count: maxPoints) : clipped
            let maxValue = max(samples.max() ?? 1, 1)
            Path { path in
                for (index, value) in samples.enumerated() {
                    let x = CGFloat(index) / CGFloat(max(samples.count - 1, 1)) * geo.size.width
                    let y = geo.size.height - CGFloat(value / maxValue) * geo.size.height
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(Color(hex: "#7CC2EF"), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

struct CompassArc: View {
    let headingDegrees: Double

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 4

            var trackPath = Path()
            trackPath.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
            context.stroke(trackPath, with: .color(.white.opacity(0.1)), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            var arcPath = Path()
            arcPath.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(headingDegrees - 135),
                endAngle: .degrees(headingDegrees - 45),
                clockwise: false
            )
            context.stroke(arcPath, with: .color(Color(hex: "#7CC2EF")), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            let northAngle = (0 - headingDegrees - 90) * .pi / 180
            let tickOuter = CGPoint(
                x: center.x + (radius + 5) * CGFloat(cos(northAngle)),
                y: center.y + (radius + 5) * CGFloat(sin(northAngle))
            )
            let tickInner = CGPoint(
                x: center.x + (radius - 5) * CGFloat(cos(northAngle)),
                y: center.y + (radius - 5) * CGFloat(sin(northAngle))
            )
            var tickPath = Path()
            tickPath.move(to: tickInner)
            tickPath.addLine(to: tickOuter)
            context.stroke(tickPath, with: .color(Color(hex: "#EF9080")), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .animation(.spring(duration: 0.3), value: headingDegrees)
    }
}

struct ComfortScoreBar: View {
    let score: Int
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            if !compact {
                HStack {
                    WidgetSmallLabel(text: "Walking Comfort")
                    Spacer()
                    Text("\(score)/10")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(scoreColor)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(.white.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(scoreColor)
                        .frame(width: geo.size.width * CGFloat(max(0, min(score, 10))) / 10)
                        .animation(.spring(duration: 0.6), value: score)
                }
            }
            .frame(height: compact ? 4 : 6)
        }
    }

    private var scoreColor: Color {
        switch score {
        case 8...: return Color(hex: "#5DCAA5")
        case 6...7: return Color(hex: "#A8D5B0")
        case 4...5: return Color(hex: "#F0C060")
        case 2...3: return Color(hex: "#EF9080")
        default: return Color(hex: "#E24B4A")
        }
    }
}

struct ComfortScoreArc: View {
    let score: Int

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 4
            let startAngle = Angle.degrees(135)
            let endAngle = Angle.degrees(405)
            let scoreAngle = Angle.degrees(135 + (270 * Double(max(0, min(score, 100))) / 100))

            var track = Path()
            track.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
            context.stroke(track, with: .color(.white.opacity(0.12)), style: StrokeStyle(lineWidth: 5, lineCap: .round))

            var fill = Path()
            fill.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: scoreAngle, clockwise: false)
            context.stroke(fill, with: .color(navWidgetComfortColor(score)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        .animation(.spring(duration: 0.8), value: score)
    }
}

struct HydrationBalanceBars: View {
    let intake: Double
    let sweatLoss: Double

    var body: some View {
        VStack(spacing: 5) {
            bar(label: "intake", value: intake, maxValue: max(intake, sweatLoss, 1), color: Color(hex: "#7CC2EF"))
            bar(label: "loss", value: sweatLoss, maxValue: max(intake, sweatLoss, 1), color: Color(hex: "#F0C060"))
        }
    }

    private func bar(label: String, value: Double, maxValue: Double, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 30, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(.white.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color)
                        .frame(width: geo.size.width * CGFloat(value / maxValue))
                }
            }
            .frame(height: 5)
        }
    }
}

struct CanopySegmentSparkline: View {
    let segments: [Double]
    var maxBars: Int = 8

    var body: some View {
        ShadeSegmentSparkline(segments: segments, maxBars: maxBars)
    }
}

struct TransitMakeItBar: View {
    let walkMinutes: Double
    let arrivalMinutes: Int

    private var canMake: Bool { walkMinutes < Double(arrivalMinutes) - 0.5 }
    private var ratio: Double { min(1.0, walkMinutes / max(1, Double(arrivalMinutes))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(.white.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(canMake ? Color(hex: "#5DCAA5") : Color(hex: "#EF9080"))
                        .frame(width: geo.size.width * CGFloat(ratio))
                    Rectangle()
                        .fill(.white)
                        .frame(width: 2)
                        .offset(x: geo.size.width - 2)
                }
            }
            .frame(height: 6)
            HStack {
                Text(String(format: "%.0f min walk", walkMinutes))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                Text(canMake ? "you'll make it" : "won't make it")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(canMake ? Color(hex: "#5DCAA5") : Color(hex: "#EF9080"))
            }
        }
    }
}

struct SunPositionDiagram: View {
    let solarAzimuth: Double
    let userHeading: Double

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 2

            var ring = Path()
            ring.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.stroke(ring, with: .color(.white.opacity(0.15)), style: StrokeStyle(lineWidth: 1))

            var heading = Path()
            heading.move(to: center)
            heading.addLine(to: CGPoint(x: center.x, y: center.y - radius + 6))
            context.stroke(heading, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

            let relativeAngle = (solarAzimuth - userHeading - 90) * .pi / 180
            let sunRadius = radius - 8
            let sunX = center.x + sunRadius * CGFloat(cos(relativeAngle))
            let sunY = center.y + sunRadius * CGFloat(sin(relativeAngle))
            var sunPath = Path()
            sunPath.addEllipse(in: CGRect(x: sunX - 5, y: sunY - 5, width: 10, height: 10))
            context.fill(sunPath, with: .color(Color(hex: "#F0C060")))
        }
    }
}

struct NavWidgetSolarPosition {
    static func compute(date: Date, lat: Double, lon: Double) -> (elevation: Double, azimuth: Double) {
        let calendar = Calendar.current
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let timeDecimal = Double(hour) + Double(minute) / 60.0

        let b = (360.0 / 365.0) * Double(dayOfYear - 81) * .pi / 180
        let eot = 9.87 * sin(2 * b) - 7.53 * cos(b) - 1.5 * sin(b)
        let solarNoon = 12.0 - (lon / 15.0) - (eot / 60.0)
        let hourAngle = 15.0 * (timeDecimal - solarNoon) * .pi / 180
        let declination = 23.45 * sin(b) * .pi / 180
        let latRad = lat * .pi / 180

        let elevation = asin(sin(latRad) * sin(declination) + cos(latRad) * cos(declination) * cos(hourAngle)) * 180 / .pi
        let azimuth = atan2(-sin(hourAngle), cos(latRad) * tan(declination) - sin(latRad) * cos(hourAngle)) * 180 / .pi

        return (elevation: elevation, azimuth: (azimuth + 360).truncatingRemainder(dividingBy: 360))
    }
}
