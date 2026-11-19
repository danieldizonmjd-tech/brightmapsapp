import CoreLocation
import SwiftUI

// MARK: - ShareRouteCard
/// A route-specific image suitable for Messages, social posts, and activity feeds.
struct ShareRouteCard: View {
    let route: Route
    let destination: String
    let fastestRoute: Route?
    let metrics: RouteCardMetrics?
    let travelMode: TravelMode

    private var routeTitle: String {
        route.displayName(for: travelMode, allowShadeFeatures: FeatureGate.isEnabled(.shadeRouting))
    }

    private var hasShadeData: Bool {
        FeatureGate.isEnabled(.shadeRouting)
            && route.shouldShowShadeFeatures
            && (!route.shadeSegments.isEmpty || route.shadeScore > 0)
    }

    private var shadePercent: Int {
        Int(route.shadeScore.rounded())
    }

    private var grade: String {
        route.toComfortRoute(uvIndex: 0, includeShade: hasShadeData).analytics.grade
    }

    private var elevationGainFt: Int {
        max(route.elevationGainFt, metrics?.elevationGain ?? 0)
    }

    private var elevationLossFt: Int {
        max(route.elevationLossFt, metrics?.elevationLoss ?? 0)
    }

    private var maxGradePercent: Int {
        Int((route.elevationProfile.map { abs($0.grade) }.max() ?? 0).rounded())
    }

    private var caloriesText: String? {
        metrics?.estimatedCalories.map { "\($0) cal" }
    }

    private var stepsText: String? {
        guard let steps = metrics?.estimatedSteps else { return nil }
        return steps >= 1000 ? String(format: "%.1fk", Double(steps) / 1000) : "\(steps)"
    }

    private var shadeDescription: String? {
        guard hasShadeData else { return nil }
        if let summary = route.shadeProseSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            return summary
        }
        if let label = route.shadeSummary?.dominantShadeLabel.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty {
            return label
        }
        return shadePercent >= 60 ? "Mostly shaded" : shadePercent >= 30 ? "Mixed shade and sun" : "Mostly exposed"
    }

    private var sunSavedMinutes: Int? {
        guard hasShadeData,
              let fastestRoute,
              fastestRoute.id != route.id else { return nil }
        let fastestSun = Double(fastestRoute.durationMinutes) * max(0, 1 - fastestRoute.shadeScore / 100)
        let selectedSun = Double(route.durationMinutes) * max(0, 1 - route.shadeScore / 100)
        let saved = fastestSun - selectedSun
        return saved > 1 ? Int(saved.rounded()) : nil
    }

    var body: some View {
        ZStack {
            Color.brightMapsForest
            paperTextureWash

            VStack(alignment: .leading, spacing: 16) {
                header

                VStack(alignment: .leading, spacing: 4) {
                    Text(routeTitle.uppercased())
                        .font(.brightSmall.weight(.bold))
                        .foregroundStyle(Color.brightMapsAmber)
                        .tracking(0.6)
                    Text(destination.isEmpty ? "Selected destination" : destination)
                        .font(.brightMetric)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.68)
                }

                mapCard

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    metric(icon: "clock.fill", label: "TIME", value: "\(route.durationMinutes) min")
                    metric(icon: "arrow.left.and.right", label: "DISTANCE", value: String(format: "%.1f mi", route.distanceMiles))
                    metric(icon: "arrow.up.right", label: "ELEVATION UP", value: "+\(elevationGainFt) ft")
                    metric(icon: "arrow.down.right", label: "ELEVATION DOWN", value: "-\(elevationLossFt) ft")
                    metric(icon: "angle", label: "MAX GRADE", value: "\(maxGradePercent)%")
                    if let caloriesText {
                        metric(icon: "flame.fill", label: "CALORIES", value: caloriesText)
                    }
                    if let stepsText {
                        metric(icon: "figure.walk", label: "STEPS", value: stepsText)
                    }
                    if hasShadeData {
                        metric(icon: "tree.fill", label: "SHADE", value: "\(shadePercent)%")
                    }
                }

                footer
            }
            .padding(20)
        }
        .frame(width: 360, height: 720)
    }

    /// Faint paper grain over the forest base — the same wash used across onboarding,
    /// so a shared route card reads as another page from the same journal.
    private var paperTextureWash: some View {
        GeometryReader { proxy in
            Image("OnboardingPaperTexture")
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .opacity(0.10)
                .blendMode(.overlay)
                .clipped()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrightMapsLogoMark(size: 38, glow: false)
                .rotationEffect(.degrees(-4))
            VStack(alignment: .leading, spacing: 1) {
                Text("BRIGHTMAPS")
                    .font(.brightCaption.weight(.black))
                    .foregroundStyle(.white)
                    .tracking(1.1)
                Text("The better way there.")
                    .font(.brightNano)
                    .foregroundStyle(Color.white.opacity(0.62))
            }
            Spacer()
            BrightMapsPinImage(size: 24)
                .frame(width: 36, height: 42)
                .rotationEffect(.degrees(5))
        }
    }

    /// The route map, pasted onto the page like a torn-out photo rather than sitting
    /// in a plain rounded rectangle — the deckle edge is seeded so it tears the same
    /// way every time this card is rendered.
    private var mapCard: some View {
        ZStack {
            TornEdgeShape(seed: 501, jaggedness: 5)
                .fill(Color.warmIvory)
                .frame(height: 224)

            RouteShareMapGraphic(route: route, hasShadeData: hasShadeData, destinationLabel: destination)
                .frame(height: 200)
                .padding(.horizontal, 10)
                .background(
                    Color(hex: "F4F1E8")
                        .clipShape(TornEdgeShape(seed: 502, jaggedness: 4))
                )
        }
        .shadow(color: .black.opacity(0.3), radius: 10, x: 0, y: 6)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Label("Grade \(grade)", systemImage: "medal.fill")
                Label(travelMode.displayName, systemImage: travelMode == .bicycling ? "bicycle" : "figure.walk")
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.76))

            if let shadeDescription {
                ZStack(alignment: .bottomLeading) {
                    Label(shadeDescription, systemImage: "tree.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.electricGreen)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    // Static doodle underline — this view is captured by ImageRenderer,
                    // so the self-animating HandDrawnUnderline (which draws itself in via
                    // .onAppear) would still be at progress 0 when the snapshot fires.
                    SketchyUnderlineShape()
                        .stroke(Color.electricGreen, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 46, height: 7)
                        .offset(x: 18, y: 3)
                }
            }

            if let saved = sunSavedMinutes {
                Text("About \(saved) fewer minutes in direct sun than the fastest option")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.brightMapsAmber)
            }
        }
    }

    private func metric(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.brightMapsForest)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(Color.brightMapsForest.opacity(0.55))
                Text(value)
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundStyle(Color.brightMapsForest)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(Color.warmIvory.opacity(0.95), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct RouteShareMapGraphic: View {
    let route: Route
    let hasShadeData: Bool
    let destinationLabel: String

    private var shortDestinationLabel: String {
        let trimmed = destinationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Destination" }
        guard trimmed.count > 22 else { return trimmed }
        return String(trimmed.prefix(21)) + "…"
    }

    var body: some View {
        Canvas { context, size in
            drawMapTexture(context: &context, size: size)
            guard route.polylineCoords.count >= 2 else { return }

            let projection = RouteProjection(coordinates: route.polylineCoords, size: size)
            let fullPath = path(for: route.polylineCoords, projection: projection)
            context.stroke(fullPath, with: .color(Color.white), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
            context.stroke(
                fullPath,
                with: .color(hasShadeData ? Color(hex: "9CA3AF") : Color.brightMapsForest),
                style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
            )

            // Same per-segment shade classification and color the live map uses
            // (BrightMapsMapView.shadeTypeUIColor / ShadeType.mapPolylineColor) —
            // not a synthetic shadePercent threshold, so this matches what the
            // user actually sees on the map (blue for building shade, etc).
            if hasShadeData {
                for segment in route.shadeSegments.sorted(by: { $0.segmentIndex < $1.segmentIndex }) {
                    let coordinates = coordinates(for: segment)
                    guard coordinates.count >= 2 else { continue }
                    let segmentPath = path(for: coordinates, projection: projection)
                    let shadeType = ShadeType.from(segment.effectiveShadeSource)
                    context.stroke(
                        segmentPath,
                        with: .color(shadeType.mapPolylineColor),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                    )
                }
            }

            if let first = route.polylineCoords.first, let last = route.polylineCoords.last {
                let startPoint = projection.point(first)
                let endPoint = projection.point(last)
                drawEndpoint(
                    at: startPoint,
                    color: Color.brightMapsForest,
                    label: "Start",
                    labelAbove: startPoint.y > size.height / 2,
                    context: &context
                )
                drawEndpoint(
                    at: endPoint,
                    color: Color(hex: "E65345"),
                    label: shortDestinationLabel,
                    labelAbove: endPoint.y > size.height / 2,
                    context: &context
                )
            }
        }
    }

    private func drawMapTexture(context: inout GraphicsContext, size: CGSize) {
        var streets = Path()
        for index in 1...5 {
            let y = size.height * CGFloat(index) / 6
            streets.move(to: CGPoint(x: 0, y: y))
            streets.addLine(to: CGPoint(x: size.width, y: y - 18))
        }
        for index in 1...4 {
            let x = size.width * CGFloat(index) / 5
            streets.move(to: CGPoint(x: x, y: 0))
            streets.addLine(to: CGPoint(x: x + 14, y: size.height))
        }
        context.stroke(streets, with: .color(Color(hex: "D9D4C7")), lineWidth: 2)
    }

    private func coordinates(for segment: RouteShadeSegment) -> [CLLocationCoordinate2D] {
        if segment.coordinates.count >= 2 { return segment.coordinates }
        if let start = segment.startCoord, let end = segment.endCoord { return [start, end] }
        guard let startPct = segment.startPct, let endPct = segment.endPct, route.polylineCoords.count >= 2 else { return [] }
        let lastIndex = route.polylineCoords.count - 1
        let startIndex = max(0, min(lastIndex, Int((startPct * Double(lastIndex)).rounded(.down))))
        guard startIndex < lastIndex else { return [] }
        let endIndex = max(startIndex + 1, min(lastIndex, Int((endPct * Double(lastIndex)).rounded(.up))))
        return Array(route.polylineCoords[startIndex...endIndex])
    }

    private func path(for coordinates: [CLLocationCoordinate2D], projection: RouteProjection) -> Path {
        var result = Path()
        guard let first = coordinates.first else { return result }
        result.move(to: projection.point(first))
        for coordinate in coordinates.dropFirst() {
            result.addLine(to: projection.point(coordinate))
        }
        return result
    }

    private func drawEndpoint(
        at point: CGPoint,
        color: Color,
        label: String,
        labelAbove: Bool,
        context: inout GraphicsContext
    ) {
        let outer = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
        let inner = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: outer), with: .color(.white))
        context.fill(Path(ellipseIn: inner), with: .color(color))

        let resolvedText = context.resolve(
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Color.brightMapsForest)
        )
        let textSize = resolvedText.measure(in: CGSize(width: 200, height: 20))
        let pillHeight = textSize.height + 6
        let verticalOffset: CGFloat = 15 + pillHeight / 2
        let labelCenterY = labelAbove ? point.y - verticalOffset : point.y + verticalOffset
        let pillRect = CGRect(
            x: point.x - textSize.width / 2 - 7,
            y: labelCenterY - pillHeight / 2,
            width: textSize.width + 14,
            height: pillHeight
        )
        context.fill(Path(roundedRect: pillRect, cornerRadius: pillHeight / 2), with: .color(.white.opacity(0.94)))
        context.draw(resolvedText, at: CGPoint(x: point.x, y: labelCenterY), anchor: .center)
    }
}

private struct RouteProjection {
    let minLongitude: Double
    let maxLongitude: Double
    let minLatitude: Double
    let maxLatitude: Double
    let size: CGSize
    let padding: CGFloat = 22

    init(coordinates: [CLLocationCoordinate2D], size: CGSize) {
        minLongitude = coordinates.map(\.longitude).min() ?? 0
        maxLongitude = coordinates.map(\.longitude).max() ?? 1
        minLatitude = coordinates.map(\.latitude).min() ?? 0
        maxLatitude = coordinates.map(\.latitude).max() ?? 1
        self.size = size
    }

    func point(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
        let longitudeSpan = max(0.000001, maxLongitude - minLongitude)
        let latitudeSpan = max(0.000001, maxLatitude - minLatitude)
        let usableWidth = max(1, size.width - padding * 2)
        let usableHeight = max(1, size.height - padding * 2)
        let x = padding + CGFloat((coordinate.longitude - minLongitude) / longitudeSpan) * usableWidth
        let y = padding + CGFloat((maxLatitude - coordinate.latitude) / latitudeSpan) * usableHeight
        return CGPoint(x: x, y: y)
    }
}

// MARK: - ShareRouteButton
struct ShareRouteButton: View {
    let route: Route
    let destination: String
    let fastestRoute: Route?
    let metrics: RouteCardMetrics?
    let travelMode: TravelMode

    @State private var isRendering = false
    @State private var shareItems: [Any] = []
    @State private var showSheet = false

    var body: some View {
        Button { renderAndShare() } label: {
            Group {
                if isRendering {
                    ProgressView().scaleEffect(0.7)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .foregroundStyle(Color.labelSecondary)
            .frame(width: 40, height: 40)
            .background(Color.cardBackground)
            .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isRendering)
        .sheet(isPresented: $showSheet) {
            ActivityView(activityItems: shareItems)
                .ignoresSafeArea()
        }
        .accessibilityLabel("Share route")
        .accessibilityHint("Exports this selected route's map and statistics")
    }

    @MainActor
    private func renderAndShare() {
        isRendering = true
        let renderer = ImageRenderer(
            content: ShareRouteCard(
                route: route,
                destination: destination,
                fastestRoute: fastestRoute,
                metrics: metrics,
                travelMode: travelMode
            )
        )
        renderer.scale = 3
        if let image = renderer.uiImage {
            let elevation = max(route.elevationGainFt, metrics?.elevationGain ?? 0)
            var description = "\(route.durationMinutes) min, \(String(format: "%.1f", route.distanceMiles)) mi, +\(elevation) ft to \(destination) with BrightMaps."
            if FeatureGate.isEnabled(.shadeRouting), route.shouldShowShadeFeatures,
               (!route.shadeSegments.isEmpty || route.shadeScore > 0) {
                description += " \(Int(route.shadeScore.rounded()))% shaded."
            }
            shareItems = [image, description]
            showSheet = true
        }
        isRendering = false
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
