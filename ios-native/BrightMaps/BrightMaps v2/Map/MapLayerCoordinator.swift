import CoreLocation
import GoogleMaps
import UIKit

final class MapLayerCoordinator: NSObject, GMSMapViewDelegate {
    private weak var mapView: GMSMapView?
    private weak var navState: LiveNavState?
    private weak var parentVC: UIViewController?
    weak var fallbackDelegate: BrightMapsMapView.Coordinator?

    private lazy var routePolylineManager = RoutePolylineManager(mapView: requireMapView())
    private lazy var gradeMarkerManager = GradeMarkerManager(mapView: requireMapView())
    private lazy var shadeTransitionManager = ShadeTransitionManager(mapView: requireMapView())
    private lazy var amenityPinManager = AmenityPinManager(mapView: requireMapView())
    private lazy var destinationETA = DestinationETAPin(mapView: requireMapView())
    private lazy var comfortHalo = ComfortHaloMarker(mapView: requireMapView())
    private lazy var turnMarkerManager = TurnMarkerManager(mapView: requireMapView())
    private lazy var sunShadowOverlay = SunShadowOverlay(mapView: requireMapView())
    private lazy var transitStopManager = TransitStopManager(mapView: requireMapView())
    private lazy var lookAheadPreview = LookAheadPreview(mapView: requireMapView())
    private lazy var segmentInspector = RouteSegmentInspector(parentViewController: parentVC)

    private var segmentIndexByPolyline: [ObjectIdentifier: Int] = [:]
    private let lookAheadSpeedThresholdMPH: Double = 0.4
    private var shadeRefreshObserver: NSObjectProtocol?
    private var lastShadowZoom: Float = -.greatestFiniteMagnitude

    init(mapView: GMSMapView, navState: LiveNavState? = nil, parentVC: UIViewController? = nil) {
        self.mapView = mapView
        self.navState = navState
        self.parentVC = parentVC
        super.init()
        mapView.delegate = self
        mapView.isMyLocationEnabled = false
        mapView.settings.myLocationButton = false
        startObservingShadeRefresh()
    }

    deinit {
        if let shadeRefreshObserver {
            NotificationCenter.default.removeObserver(shadeRefreshObserver)
        }
    }

    func updateParentViewController(_ parentVC: UIViewController?) {
        self.parentVC = parentVC
        segmentInspector.updateParentViewController(parentVC)
    }

    func loadRoute(
        segments: [RouteSegment],
        turnMarkers: [RouteTurnMarker],
        amenities: [AmenityPoint],
        shadowPolygons: [ShadowPolygon],
        destinationCoordinate: CLLocationCoordinate2D,
        transitStops: [TransitStop] = []
    ) {
        // BrightMapsMapView owns the visible route line. Keep this manager for
        // navigation progress only so live navigation does not draw a second,
        // heavier copy of every route segment.
        routePolylineManager.clear()
        segmentIndexByPolyline.removeAll()
        turnMarkerManager.placeMarkers(for: turnMarkers)
        amenityPinManager.placeAmenities(amenities)
        destinationETA.place(at: destinationCoordinate)
        sunShadowOverlay.startObservingShadeRefresh()
        sunShadowOverlay.updateFromSegments(segments)

        if transitStops.isEmpty {
            transitStopManager.clearMarkers()
        } else {
            transitStopManager.placeStops(transitStops, nextStopIndex: 0)
        }
    }

    func updateLiveState(
        coordinate: CLLocationCoordinate2D,
        heading: Double,
        speedMPH: Double,
        completedCoordinates: [CLLocationCoordinate2D],
        comfortScore: Int,
        arrivalTime: Date,
        remainingMinutes: Int,
        remainingMiles: Double,
        aheadCoordinates: [CLLocationCoordinate2D]
    ) {
        comfortHalo.update(coordinate: coordinate, heading: heading, comfortScore: comfortScore)
        routePolylineManager.updateProgress(currentCoordinate: coordinate, completedCoordinates: completedCoordinates)
        destinationETA.updateETA(arrivalTime: arrivalTime, remainingMinutes: remainingMinutes, remainingMiles: remainingMiles)

        if speedMPH < lookAheadSpeedThresholdMPH {
            lookAheadPreview.show(from: coordinate, aheadCoordinates: aheadCoordinates)
        } else {
            lookAheadPreview.hide()
        }
    }

    func updateUserPuck(coordinate: CLLocationCoordinate2D, heading: Double, comfortScore: Int) {
        comfortHalo.update(coordinate: coordinate, heading: heading, comfortScore: comfortScore)
    }

    func clearUserPuck() {
        comfortHalo.remove()
    }

    func clearNavigationRouteLayers() {
        routePolylineManager.clear()
        gradeMarkerManager.clearMarkers()
        shadeTransitionManager.clearMarkers()
        turnMarkerManager.clearMarkers()
        amenityPinManager.clearMarkers()
        destinationETA.remove()
        sunShadowOverlay.clearPolygons()
        transitStopManager.clearMarkers()
        lookAheadPreview.hide()
        segmentInspector.dismissCard()
        segmentIndexByPolyline.removeAll()
    }

    func clearAll() {
        clearNavigationRouteLayers()
        comfortHalo.remove()
    }

    func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
        updateShadowZoomIfNeeded(position.zoom, force: true)
        fallbackDelegate?.mapView(mapView, idleAt: position)
    }

    func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
        fallbackDelegate?.mapView(mapView, willMove: gesture)
    }

    func mapView(_ mapView: GMSMapView, didTap overlay: GMSOverlay) {
        fallbackDelegate?.mapView(mapView, didTap: overlay)
    }

    func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
        if marker.userData is TurnMarkerReference {
            return true
        }

        if marker.userData is AmenityPoint || marker.userData is TransitStop {
            return false
        }

        return fallbackDelegate?.mapView(mapView, didTap: marker) ?? false
    }

    func mapView(_ mapView: GMSMapView, didChange position: GMSCameraPosition) {
        updateShadowZoomIfNeeded(position.zoom)
    }

    private func updateShadowZoomIfNeeded(_ zoom: Float, force: Bool = false) {
        guard force || abs(zoom - lastShadowZoom) >= 0.25 else { return }
        lastShadowZoom = zoom
        sunShadowOverlay.handleZoomChange(zoom: zoom)
    }

    func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
        segmentInspector.dismissCard()
        fallbackDelegate?.mapView(mapView, didTapAt: coordinate)
    }

    func mapView(_ mapView: GMSMapView, didTapPOIWithPlaceID placeID: String, name: String, location: CLLocationCoordinate2D) {
        fallbackDelegate?.mapView(mapView, didTapPOIWithPlaceID: placeID, name: name, location: location)
    }

    private func requireMapView() -> GMSMapView {
        guard let mapView else {
            fatalError("MapLayerCoordinator mapView was released")
        }
        return mapView
    }

    private func startObservingShadeRefresh() {
        guard shadeRefreshObserver == nil else { return }
        shadeRefreshObserver = NotificationCenter.default.addObserver(
            forName: .shadeDataRefreshed,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self, let segments = notification.object as? [RouteSegment] else { return }
            // Turn markers now come from real per-step maneuvers (set once
            // at loadRoute time), not shade-segment geometry — no need to
            // recompute them when shade data refreshes.
            self.sunShadowOverlay.updateFromSegments(segments)
        }
    }
}

private struct TurnMarkerReference {}

private final class TurnMarkerManager {
    private weak var mapView: GMSMapView?
    private var markers: [GMSMarker] = []

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    /// Places one marker per REAL turn maneuver (Google's own per-step
    /// data), not per geometric bend in the route's shade-sampling polyline
    /// — that geometry-based heuristic used to fire on ordinary street
    /// curvature, producing turn arrows at points that were never turns.
    func placeMarkers(for turnMarkers: [RouteTurnMarker]) {
        clearMarkers()
        for turn in turnMarkers {
            let marker = GMSMarker(position: turn.coordinate)
            marker.iconView = TurnMarkerView(direction: direction(for: turn.maneuver))
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.zIndex = 26
            marker.userData = TurnMarkerReference()
            marker.map = mapView
            markers.append(marker)
        }
    }

    func clearMarkers() {
        markers.forEach { $0.map = nil }
        markers.removeAll()
    }

    private func direction(for maneuver: Maneuver) -> TurnMarkerView.Direction {
        switch maneuver {
        case .uturnLeft, .uturnRight: return .uTurn
        case .turnLeft, .turnSharpLeft: return .left
        default: return .right
        }
    }
}

private final class TurnMarkerView: UIView {
    enum Direction {
        case left
        case right
        case uTurn
    }

    init(direction: Direction) {
        super.init(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        backgroundColor = .clear

        let circle = UIView(frame: bounds)
        circle.backgroundColor = UIColor(hex: "#123D2B")
        circle.layer.cornerRadius = 17
        circle.layer.borderWidth = 2
        circle.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        circle.layer.shadowColor = UIColor.black.cgColor
        circle.layer.shadowOpacity = 0.22
        circle.layer.shadowRadius = 5
        circle.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(circle)

        let symbol: String
        switch direction {
        case .left: symbol = "arrow.turn.up.left"
        case .right: symbol = "arrow.turn.up.right"
        case .uTurn: symbol = "arrow.uturn.left"
        }
        let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .black)
        let imageView = UIImageView(image: UIImage(systemName: symbol, withConfiguration: config))
        imageView.tintColor = .white
        imageView.contentMode = .scaleAspectFit
        imageView.frame = bounds.insetBy(dx: 8, dy: 8)
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension UIView {
    var nearestViewController: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let viewController = current as? UIViewController {
                return viewController
            }
            responder = current.next
        }
        return nil
    }
}

extension RouteSegment {
    static func derived(from route: RoutePolyline) -> [RouteSegment] {
        if !route.stepSegments.isEmpty {
            let segments = route.stepSegments.enumerated().compactMap { index, step -> RouteSegment? in
                guard step.coords.count >= 2 else { return nil }
                return RouteSegment(
                    coordinates: step.coords,
                    distanceMiles: step.coords.distanceMiles(),
                    shadePercent: shadePercent(for: index, route: route),
                    gradePercent: gradePercent(for: index, route: route),
                    surfaceType: surfaceType(from: step.stepType),
                    noiseDB: noiseDB(for: index, route: route),
                    canopyPercent: canopyPercent(for: index, route: route),
                    aqiEstimate: aqiEstimate(for: index, route: route)
                )
            }
            if !segments.isEmpty { return segments }
        }

        let coords = route.coords
        guard coords.count >= 2 else { return [] }
        let targetSegmentCount = min(12, max(1, coords.count / 6))
        let stepSize = max(1, (coords.count - 1) / targetSegmentCount)
        var start = 0
        var derived: [RouteSegment] = []

        while start < coords.count - 1 {
            let end = min(coords.count - 1, start + stepSize)
            let segmentCoords = Array(coords[start...end])
            derived.append(
                RouteSegment(
                    coordinates: segmentCoords,
                    distanceMiles: segmentCoords.distanceMiles(),
                    shadePercent: route.shadeScore,
                    gradePercent: 0,
                    surfaceType: .paved,
                    noiseDB: 55,
                    canopyPercent: route.shadeScore,
                    aqiEstimate: 42
                )
            )
            start = end
        }

        return derived
    }

    static func derived(from route: Route) -> [RouteSegment] {
        let shadeAvailable = route.shouldShowShadeFeatures
        if !route.stepSegments.isEmpty {
            let segments = route.stepSegments.enumerated().compactMap { index, step -> RouteSegment? in
                guard step.coords.count >= 2 else { return nil }
                return RouteSegment(
                    coordinates: step.coords,
                    distanceMiles: step.coords.distanceMiles(),
                    shadePercent: shadeAvailable ? shadePercent(for: index, route: route) : 0,
                    gradePercent: gradePercent(for: index, route: route),
                    surfaceType: surfaceType(from: step.stepType),
                    noiseDB: noiseDB(for: index, route: route),
                    canopyPercent: canopyPercent(for: index, route: route),
                    aqiEstimate: aqiEstimate(for: index, route: route),
                    shadeConfidence: shadeAvailable ? max(route.shadeConfidence, 0.5) : 0
                )
            }
            if !segments.isEmpty { return segments }
        }

        let coords = route.polylineCoords
        guard coords.count >= 2 else { return [] }
        let targetSegmentCount = min(50, max(1, coords.count / 6))
        let stepSize = max(1, (coords.count - 1) / targetSegmentCount)
        var start = 0
        var derived: [RouteSegment] = []

        while start < coords.count - 1 {
            let end = min(coords.count - 1, start + stepSize)
            let segmentCoords = Array(coords[start...end])
            derived.append(
                RouteSegment(
                    coordinates: segmentCoords,
                    distanceMiles: segmentCoords.distanceMiles(),
                    shadePercent: shadeAvailable ? route.shadeScore : 0,
                    gradePercent: 0,
                    surfaceType: .paved,
                    noiseDB: Int((45 + route.noiseScore * 0.35).rounded()),
                    canopyPercent: route.greenScore,
                    aqiEstimate: Int(route.aqiScore.rounded()),
                    shadeConfidence: shadeAvailable ? max(route.shadeConfidence, 0.5) : 0
                )
            )
            start = end
        }

        return derived
    }

    private static func shadePercent(for index: Int, route: RoutePolyline) -> Double {
        if let averaged = overlapAveragedShadePercent(forStepIndex: index, stepSegments: route.stepSegments, shadeSegments: route.shadeSegments) {
            return averaged
        }
        if let shadeSegment = matchedShadeSegment(forStepIndex: index, stepSegments: route.stepSegments, shadeSegments: route.shadeSegments) {
            return clampPercent(shadeSegment.shadePercent)
        }
        if index < route.stepScores.count {
            return percentValue(
                route.stepScores[index]["shade"]
                    ?? route.stepScores[index]["shade_percent"]
                    ?? route.stepScores[index]["comfort"]
            ) ?? clampPercent(route.shadeScore)
        }
        return clampPercent(route.shadeScore)
    }

    private static func shadePercent(for index: Int, route: Route) -> Double {
        if let averaged = overlapAveragedShadePercent(forStepIndex: index, stepSegments: route.stepSegments, shadeSegments: route.shadeSegments) {
            return averaged
        }
        if let shadeSegment = matchedShadeSegment(forStepIndex: index, stepSegments: route.stepSegments, shadeSegments: route.shadeSegments) {
            return clampPercent(shadeSegment.shadePercent)
        }
        if index < route.steps.count {
            return percentValue(
                route.steps[index].segmentScores["shade"]
                    ?? route.steps[index].segmentScores["shade_percent"]
                    ?? route.steps[index].segmentScores["comfort"]
            ) ?? clampPercent(route.shadeScore)
        }
        return clampPercent(route.shadeScore)
    }

    /// A turn-by-turn step's TRUE average shade — the overlap-weighted mean
    /// of every backend shade segment whose [startPct,endPct] range
    /// intersects the step's own range, not just whichever single segment
    /// happens to contain the step's midpoint. The backend generates shade
    /// segments every ~20-50m (often 50-100+ per route) while a route might
    /// have only a handful of turn-by-turn steps, so one step commonly spans
    /// many shade segments with real variation between them. Point-sampling
    /// one of them and calling it "the step's shade" is what let the live-nav
    /// shade widget (which distance-weight-averages these per-step values)
    /// disagree with the route card's shade % (the backend's own full
    /// weighted average over ALL shade segments) — sometimes by a lot, on
    /// routes with few steps and high shade variance.
    private static func overlapAveragedShadePercent(
        forStepIndex index: Int,
        stepSegments: [RouteStepSegment],
        shadeSegments: [RouteShadeSegment]
    ) -> Double? {
        guard !shadeSegments.isEmpty, index >= 0, index < stepSegments.count else { return nil }
        guard shadeSegments.contains(where: { $0.startPct != nil && $0.endPct != nil }) else { return nil }

        let totalMiles = stepSegments.reduce(0.0) { $0 + $1.coords.distanceMiles() }
        guard totalMiles > 0 else { return nil }

        var cumulativeMiles = 0.0
        for i in 0..<index {
            cumulativeMiles += stepSegments[i].coords.distanceMiles()
        }
        let stepMiles = stepSegments[index].coords.distanceMiles()
        let stepStart = cumulativeMiles / totalMiles
        let stepEnd = (cumulativeMiles + stepMiles) / totalMiles
        guard stepEnd > stepStart else { return nil }

        var weightedSum = 0.0
        var weightTotal = 0.0
        for segment in shadeSegments {
            guard let segStart = segment.startPct, let segEnd = segment.endPct, segEnd > segStart else { continue }
            let overlapStart = max(stepStart, segStart)
            let overlapEnd = min(stepEnd, segEnd)
            guard overlapEnd > overlapStart else { continue }
            let weight = overlapEnd - overlapStart
            weightedSum += segment.shadePercent * weight
            weightTotal += weight
        }
        guard weightTotal > 0 else { return nil }
        return clampPercent(weightedSum / weightTotal)
    }

    /// Matches a turn-by-turn step to the shade segment covering that same
    /// stretch of the route, by proportional distance along the whole route
    /// (startPct/endPct), not by raw index. shadeSegments are computed by
    /// the backend per polyline-point-pair — often hundreds of tiny
    /// segments — while stepSegments are turn-by-turn directions steps,
    /// typically a few dozen. The two only coincidentally share index
    /// ranges; matching `shadeSegments[i].segmentIndex == stepIndex`
    /// compared entirely unrelated positions along the route, which is why
    /// the map's shade color segmentation didn't track the real geography.
    private static func matchedShadeSegment(
        forStepIndex index: Int,
        stepSegments: [RouteStepSegment],
        shadeSegments: [RouteShadeSegment]
    ) -> RouteShadeSegment? {
        guard !shadeSegments.isEmpty else { return nil }
        guard index >= 0, index < stepSegments.count else {
            return shadeSegments.first(where: { $0.segmentIndex == index })
        }
        let hasPositions = shadeSegments.contains { $0.startPct != nil && $0.endPct != nil }
        guard hasPositions else {
            return shadeSegments.first(where: { $0.segmentIndex == index })
        }

        let totalMiles = stepSegments.reduce(0.0) { $0 + $1.coords.distanceMiles() }
        guard totalMiles > 0 else { return shadeSegments.first }

        var cumulativeMiles = 0.0
        for i in 0..<index {
            cumulativeMiles += stepSegments[i].coords.distanceMiles()
        }
        let stepMiles = stepSegments[index].coords.distanceMiles()
        let midpointFraction = (cumulativeMiles + stepMiles / 2.0) / totalMiles

        if let overlapping = shadeSegments.first(where: { segment in
            guard let start = segment.startPct, let end = segment.endPct else { return false }
            return midpointFraction >= start && midpointFraction <= end
        }) {
            return overlapping
        }
        // No segment's range directly contains the midpoint (gaps/rounding
        // at the edges) — fall back to the nearest segment by midpoint.
        return shadeSegments.min(by: { lhs, rhs in
            let lhsMid = ((lhs.startPct ?? 0) + (lhs.endPct ?? 0)) / 2.0
            let rhsMid = ((rhs.startPct ?? 0) + (rhs.endPct ?? 0)) / 2.0
            return abs(lhsMid - midpointFraction) < abs(rhsMid - midpointFraction)
        })
    }

    private static func gradePercent(for index: Int, route: RoutePolyline) -> Double {
        guard index < route.stepScores.count else { return 0 }
        return route.stepScores[index]["grade_percent"]
            ?? route.stepScores[index]["grade"]
            ?? route.stepScores[index]["slope"]
            ?? 0
    }

    private static func gradePercent(for index: Int, route: Route) -> Double {
        if index < route.elevationProfile.count {
            return route.elevationProfile[index].grade
        }
        if index < route.steps.count {
            return route.steps[index].segmentScores["grade_percent"]
                ?? route.steps[index].segmentScores["grade"]
                ?? route.steps[index].segmentScores["slope"]
                ?? 0
        }
        return 0
    }

    private static func noiseDB(for index: Int, route: RoutePolyline) -> Int {
        guard index < route.stepScores.count else { return 55 }
        if let direct = route.stepScores[index]["noise_db"] {
            return Int(direct.rounded())
        }
        guard let score = percentValue(route.stepScores[index]["noise"]) else { return 55 }
        return Int((45 + min(100, max(0, score)) * 0.35).rounded())
    }

    private static func noiseDB(for index: Int, route: Route) -> Int {
        guard index < route.steps.count else { return Int((45 + route.noiseScore * 0.35).rounded()) }
        if let direct = route.steps[index].segmentScores["noise_db"] {
            return Int(direct.rounded())
        }
        guard let score = percentValue(route.steps[index].segmentScores["noise"]) else {
            return Int((45 + route.noiseScore * 0.35).rounded())
        }
        return Int((45 + min(100, max(0, score)) * 0.35).rounded())
    }

    private static func canopyPercent(for index: Int, route: RoutePolyline) -> Double {
        guard index < route.stepScores.count else { return clampPercent(route.shadeScore) }
        return percentValue(route.stepScores[index]["canopy"] ?? route.stepScores[index]["green"])
            ?? clampPercent(route.shadeScore)
    }

    private static func canopyPercent(for index: Int, route: Route) -> Double {
        guard index < route.steps.count else { return clampPercent(route.greenScore) }
        return percentValue(route.steps[index].segmentScores["canopy"] ?? route.steps[index].segmentScores["green"])
            ?? clampPercent(route.greenScore)
    }

    private static func aqiEstimate(for index: Int, route: RoutePolyline) -> Int {
        guard index < route.stepScores.count else { return 42 }
        if let direct = route.stepScores[index]["aqi_estimate"] ?? route.stepScores[index]["aqi"] {
            return Int(min(500, max(0, direct <= 1 ? direct * 100 : direct)).rounded())
        }
        return 42
    }

    private static func aqiEstimate(for index: Int, route: Route) -> Int {
        guard index < route.steps.count else { return Int(route.aqiScore.rounded()) }
        if let direct = route.steps[index].segmentScores["aqi_estimate"] ?? route.steps[index].segmentScores["aqi"] {
            return Int(min(500, max(0, direct <= 1 ? direct * 100 : direct)).rounded())
        }
        return Int(route.aqiScore.rounded())
    }

    private static func surfaceType(from stepType: String) -> SurfaceType {
        let lower = stepType.lowercased()
        if lower.contains("stair") { return .stairs }
        if lower.contains("cross") { return .crosswalk }
        if lower.contains("bridge") { return .bridge }
        if lower.contains("gravel") { return .gravel }
        if lower.contains("trail") || lower.contains("unpaved") { return .unpaved }
        return .paved
    }

    private static func percentValue(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return clampPercent(value <= 1 ? value * 100 : value)
    }

    private static func clampPercent(_ value: Double) -> Double {
        min(100, max(0, value))
    }
}

extension AmenityPoint {
    nonisolated init?(restStop: RestStop) {
        let type: AmenityType
        switch restStop.kind {
        case .water:
            type = .waterFountain
        case .restroom:
            type = .restroom
        case .bench:
            type = .bench
        case .shelter, .cafe, .bicycleParking:
            type = .shelter
        }

        self.init(
            id: UUID(uuidString: restStop.id) ?? UUID(),
            type: type,
            coordinate: CLLocationCoordinate2D(latitude: restStop.lat, longitude: restStop.lng),
            name: restStop.name,
            distanceFromRouteFt: restStop.distanceToRouteMeters * 3.28084
        )
    }
}

extension TransitStop {
    static func derived(from route: RoutePolyline) -> [TransitStop] {
        route.stepSegments.enumerated().compactMap { index, segment in
            let type = segment.stepType.lowercased()
            guard type.contains("transit") || type.contains("bus") || type.contains("rail") || type.contains("train"),
                  let coordinate = segment.coords.last else { return nil }

            return TransitStop(
                coordinate: coordinate,
                name: "Stop \(index + 1)",
                routeLabel: route.routeName.isEmpty ? "Transit" : route.routeName,
                sequenceIndex: index,
                realtimeArrivalMin: max(1, route.durationMinutes - index * 3)
            )
        }
    }
}
