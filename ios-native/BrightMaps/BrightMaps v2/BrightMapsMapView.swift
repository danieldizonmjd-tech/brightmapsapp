// Requires Google Maps iOS SDK via CocoaPods — see Podfile
// API key loaded from GoogleService-Info.plist — call GMSServices.provideAPIKey before map init
import SwiftUI
import CoreLocation
import GoogleMaps


// MARK: - RouteTurnMarker

/// A real, Google-reported turn maneuver location — used to place on-map turn
/// arrows. Deliberately separate from RouteSegment (shade/comfort sampling
/// geometry): using that geometry's bearing changes as a turn heuristic used
/// to fire on ordinary polyline curvature (e.g. a street's natural bend
/// crossing a grid), producing turn arrows where the real route never turns.
struct RouteTurnMarker {
    var coordinate: CLLocationCoordinate2D
    var maneuver: Maneuver
}

extension Array where Element == RouteStep {
    /// Only maneuvers a walker would actually recognize as "a turn" —
    /// excludes slight turns (barely perceptible on foot) and non-turn
    /// maneuvers (straight, depart, arrive, merge, fork, ramp, roundabout).
    var significantTurnMarkers: [RouteTurnMarker] {
        let realTurns: Set<Maneuver> = [
            .turnLeft, .turnRight, .turnSharpLeft, .turnSharpRight, .uturnLeft, .uturnRight
        ]
        return compactMap { step in
            guard realTurns.contains(step.maneuver) else { return nil }
            return RouteTurnMarker(coordinate: step.coordinate, maneuver: step.maneuver)
        }
    }
}

// MARK: - RoutePolyline
struct RoutePolyline: Identifiable, Equatable {
    var id: UUID
    var coords: [CLLocationCoordinate2D]
    var color: Color
    var strokeWidth: CGFloat
    var isSelected: Bool
    var trafficLevel: TrafficLevel = .light
    var transitLineColor: Color? = nil
    var durationMinutes: Int = 0
    var routeName: String = ""
    var shadeScore: Double = 0
    var elevationGainFt: Int = 0
    var isRecommended: Bool = false
    var routeType: RouteType = .fastest
    var stepSegments: [RouteStepSegment] = []
    var stepScores: [[String: Double]] = []
    var shadeSegments: [RouteShadeSegment] = []
    var shadeCertified: Bool = false
    var shadeSegmentColoringEnabled: Bool = false
    var shadeDataTier: String = "unknown"
    var elevationProfile: [ElevationProfilePoint] = []
    var turnMarkers: [RouteTurnMarker] = []
    var renderVersion: Int = 0
    /// Traffic-stress (PQS) quality — free tier, no FeatureGate check. Drives
    /// the `.stress` route-line display mode below.
    var pathQuality: RoutePathQuality? = nil

    var hasUsableShadeSegments: Bool {
        !shadeSegments.isEmpty && shadeDataTier != "unsupported"
    }

    /// Include isSelected so updateUIView redraws when selection changes.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.isSelected == rhs.isSelected
            && lhs.durationMinutes == rhs.durationMinutes
            && lhs.routeName == rhs.routeName
            && Int(lhs.shadeScore.rounded()) == Int(rhs.shadeScore.rounded())
            && lhs.trafficLevel == rhs.trafficLevel
            && lhs.routeType == rhs.routeType
            && lhs.shadeCertified == rhs.shadeCertified
            && lhs.shadeSegmentColoringEnabled == rhs.shadeSegmentColoringEnabled
            && lhs.shadeDataTier == rhs.shadeDataTier
            && lhs.renderVersion == rhs.renderVersion
            && lhs.coords.count == rhs.coords.count
            && lhs.stepSegments.count == rhs.stepSegments.count
            && lhs.stepScores.count == rhs.stepScores.count
            && lhs.shadeSegments.count == rhs.shadeSegments.count
            && lhs.turnMarkers.count == rhs.turnMarkers.count
            && lhs.pathQuality == rhs.pathQuality
    }
}

private extension MapBounds {
    func contains(_ coordinate: CLLocationCoordinate2D, marginMeters: Double) -> Bool {
        let latMargin = marginMeters / 111_320.0
        let lngMargin = marginMeters / max(1, cos(coordinate.latitude * .pi / 180) * 111_320.0)
        return coordinate.latitude >= south - latMargin
            && coordinate.latitude <= north + latMargin
            && coordinate.longitude >= west - lngMargin
            && coordinate.longitude <= east + lngMargin
    }
}

// MARK: - BrightMarker
struct BrightMarker: Identifiable, Equatable {
    var id: UUID
    var coordinate: CLLocationCoordinate2D
    var title: String
    var category: String
    var color: Color
    var showsTitle: Bool = false
}

// MARK: - BrightMapsMapView (Google Maps)
struct BrightMapsMapView: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var cameraPosition: CameraPosition
    @Binding var routePolylines: [RoutePolyline]
    @Binding var fitBoundsRequest: FitBoundsRequest?
    @Binding var mapStyleJSON: String
    @Binding var markers: [BrightMarker]
    @Binding var shadeLayerData: ShadeLayerData?
    @Binding var crimeLayerData: CrimeLayerData?
    @Binding var bikeLayerData: BikeLayerData?
    @Binding var aqiLayerData: AQILayerData?
    @Binding var restStopLayerData: RestStopLayerData?
    @Binding var amenitiesLayerData: RestStopLayerData?
    @Binding var mapLayerData: [String: MapLayerData]
    @Binding var selectedMapLayerFeatureID: String?
    @Binding var comfortCanvasData: ComfortCanvasData?
    @Binding var trafficEnabled: Bool
    @Binding var transitEnabled: Bool
    @Binding var bikingEnabled: Bool
    @Binding var mapViewMode: MapViewMode
    @Binding var travelMode: TravelMode
    @Binding var showRouteLabels: Bool
    var routeRevealStage: RouteRevealStage = .settled
    /// Whether the route line encodes shade type or terrain/elevation.
    var routeLineDisplayMode: RouteLineDisplayMode = .shade
    /// Optional per-segment comfort scores for the selected route.
    var segmentScores: [SegmentScore]? = nil
    /// Color scheme for route segment coloring.
    var routeColorScheme: RouteColorScheme = .comfort
    /// Whether to use segment score coloring instead of default route styling.
    var useScoreColoring: Bool = false
    /// Active navigation progress for route styling during turn-by-turn.
    var navigationCurrentSegmentIndex: Int = 0
    /// Shade overlays for the remaining route during live navigation.
    var navigationShadeSegments: [ShadeSegment] = []
    /// Small highlighted curve shown near the next maneuver.
    var navigationTurnPreviewCoords: [CLLocationCoordinate2D] = []
    /// Whether the active navigation session is currently rerouting.
    var navigationRerouting: Bool = false
    /// Enables navigation-specific route styling.
    var isNavigationActive: Bool = false
    /// Live location/heading values used by the on-map navigation visual system.
    var currentUserLocation: CLLocation? = nil
    var currentHeadingDegrees: Double = 0
    var currentSpeedMPH: Double = 0
    var navigationComfortScore: Int = 65
    var navigationRemainingMinutes: Int? = nil
    var navigationRemainingDistanceMiles: Double? = nil
    var isPinpointDestinationSelecting: Bool = false
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    /// Called when the user long-presses an empty map area (pinned destination flow).
    var onMapLongPress: ((CLLocationCoordinate2D) -> Void)?
    var onMarkerTap: ((BrightMarker) -> Void)?
    var onRestStopTap: ((String) -> Void)?
    var onPOITap: ((String, String, CLLocationCoordinate2D) -> Void)?
    /// Called when the user taps an unselected route polyline; passes the tapped route's UUID.
    var onPolylineTap: ((UUID) -> Void)?
    /// Called when the visible map region changes (for shadow overlay updates).
    var onRegionChanged: ((MapBounds) -> Void)? = nil
    /// Called when the user starts panning/rotating/zooming the map.
    var onUserGestureStart: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> GMSMapView {
        let camera = GMSCameraPosition.camera(
            withLatitude: cameraPosition.latitude,
            longitude: cameraPosition.longitude,
            zoom: cameraPosition.zoom,
            bearing: 0,
            viewingAngle: 0
        )
        let options = GMSMapViewOptions()
        options.camera = camera
        options.frame = .zero
        let mapView = GMSMapView(options: options)
        mapView.delegate = context.coordinator

        let initialStyleJSON = effectiveMapStyleJSON
        let initiallyUsesGoogleDefaultLayers = colorScheme != .dark && (transitEnabled || bikingEnabled)
        if !initiallyUsesGoogleDefaultLayers,
           let style = try? GMSMapStyle(jsonString: initialStyleJSON) {
            mapView.mapStyle = style
        }
        // Mark style as applied so updateUIView skips the first redundant application
        context.coordinator.lastStyleJSON = initialStyleJSON
        context.coordinator.lastOverlaySignature = initiallyUsesGoogleDefaultLayers
            ? "google-default-layers"
            : "brightmaps-\(colorScheme == .dark ? "dark" : "light")"

        mapView.isMyLocationEnabled = !isNavigationActive
        mapView.settings.myLocationButton = false
        mapView.settings.compassButton = false
        mapView.settings.rotateGestures = true
        mapView.isBuildingsEnabled = false   // reduces render load (especially in simulator)
        mapView.isIndoorEnabled = false      // disable indoor layer
        mapView.isTrafficEnabled = trafficEnabled
        mapView.padding = UIEdgeInsets(top: 0, left: 0, bottom: 200, right: 0)

        context.coordinator.mapView = mapView
        let layerCoordinator = context.coordinator.ensureMapLayerCoordinator(on: mapView)
        layerCoordinator.updateParentViewController(mapView.nearestViewController)
        mapView.isMyLocationEnabled = !isNavigationActive
        return mapView
    }

    func updateUIView(_ mapView: GMSMapView, context: Context) {
        // Coordinator.parent is only set once in makeCoordinator(); without
        // this resync it stays frozen at whatever this struct's values were
        // when the map was first created (notably routeLineDisplayMode stuck
        // at its initial .shade default), so drawing logic that reads
        // parent.* — like hasUsableDataForCurrentMode — never sees later
        // toggles even though this method's own `self` is always fresh.
        context.coordinator.parent = self
        let layerCoordinator = context.coordinator.ensureMapLayerCoordinator(on: mapView)
        layerCoordinator.updateParentViewController(mapView.nearestViewController)
        mapView.delegate = layerCoordinator
        mapView.isMyLocationEnabled = !isNavigationActive

        // ── Map style + type (unified to avoid double-apply) ──────────────────
        let targetType: GMSMapViewType
        switch mapViewMode {
        case .standard:  targetType = .normal
        case .satellite: targetType = .hybrid
        case .terrain:   targetType = .terrain
        }
        let usesGoogleDefaultLayers = colorScheme != .dark && (transitEnabled || bikingEnabled)
        let overlaySignature = usesGoogleDefaultLayers ? "google-default-layers" : "brightmaps-\(colorScheme == .dark ? "dark" : "light")"
        let effectiveStyleJSON = effectiveMapStyleJSON
        let styleChanged = context.coordinator.lastStyleJSON != effectiveStyleJSON
            || context.coordinator.lastOverlaySignature != overlaySignature
        let mapTypeChanged = mapView.mapType != targetType
        if mapTypeChanged { mapView.mapType = targetType }
        if styleChanged || mapTypeChanged {
            if targetType == .normal, !usesGoogleDefaultLayers {
                if let style = try? GMSMapStyle(jsonString: effectiveStyleJSON) {
                    mapView.mapStyle = style
                }
            } else {
                // Transit/bike toggles use Google's default SDK rendering rather
                // than BrightMaps JSON overrides that imitate unavailable layers.
                mapView.mapStyle = nil
            }
            context.coordinator.lastStyleJSON = effectiveStyleJSON
            context.coordinator.lastOverlaySignature = overlaySignature
        }

        // Update camera if changed
        let cp = cameraPosition
        if context.coordinator.lastCameraPosition != cp {
            let gmsCamera = GMSCameraPosition.camera(
                withLatitude: cp.latitude,
                longitude: cp.longitude,
                zoom: cp.zoom,
                bearing: cp.bearing,
                viewingAngle: cp.viewingAngle
            )
            mapView.animate(to: gmsCamera)
            context.coordinator.lastCameraPosition = cp
        }

        #if DEBUG
        print("[ShadeDebug] updateUIView polylineEqualityCheck changed=\(context.coordinator.lastRoutePolylines != routePolylines) newCounts=\(routePolylines.map { $0.shadeSegments.count }) oldCounts=\(context.coordinator.lastRoutePolylines.map { $0.shadeSegments.count }) mode=\(routeLineDisplayMode)")
        #endif
        // Redraw polylines if routes, travel mode, or label visibility changed
        if context.coordinator.lastRoutePolylines != routePolylines
            || context.coordinator.lastTravelMode != travelMode
            || context.coordinator.lastShowRouteLabels != showRouteLabels
            || context.coordinator.lastRouteRevealStage != routeRevealStage {
            context.coordinator.drawRoutePolylines(on: mapView, routes: routePolylines, travelMode: travelMode)
            context.coordinator.updateETAMarkers(on: mapView, routes: routePolylines, showRouteLabels: showRouteLabels, travelMode: travelMode)
            context.coordinator.lastRoutePolylines = routePolylines
            context.coordinator.lastTravelMode = travelMode
            context.coordinator.lastShowRouteLabels = showRouteLabels
            context.coordinator.lastRouteRevealStage = routeRevealStage
        }

        let isLandscapeLayout = mapView.bounds.width > mapView.bounds.height
        let targetPadding: UIEdgeInsets
        if isPinpointDestinationSelecting {
            targetPadding = .zero
        } else if isNavigationActive {
            targetPadding = isLandscapeLayout
                ? UIEdgeInsets(top: 112, left: 12, bottom: 28, right: 258)
                : UIEdgeInsets(top: 116, left: 0, bottom: 234, right: 0)
        } else {
            targetPadding = UIEdgeInsets(top: 0, left: 0, bottom: 200, right: 0)
        }
        if mapView.padding != targetPadding {
            mapView.padding = targetPadding
        }

        let navigationSignature = [
            isNavigationActive ? "1" : "0",
            "\(navigationCurrentSegmentIndex)",
            navigationRerouting ? "1" : "0",
            "\(navigationShadeSegments.count)",
            "\(navigationTurnPreviewCoords.count)",
            navigationTurnPreviewCoords.last.map { "\($0.latitude.rounded())-\($0.longitude.rounded())" } ?? "none"
        ].joined(separator: "|")
        if context.coordinator.lastNavigationSignature != navigationSignature
            || context.coordinator.lastRoutePolylines != routePolylines {
            context.coordinator.drawNavigationOverlays(on: mapView, routes: routePolylines)
            context.coordinator.lastNavigationSignature = navigationSignature
        }
        
        // Score-colored route overlay (when enabled and scores are available)
        if useScoreColoring,
           let scores = segmentScores,
           !scores.isEmpty,
           let selectedRoute = routePolylines.first(where: { $0.isSelected }) {
            // Redraw if scores count or color scheme changed
            if context.coordinator.lastSegmentScoresCount != scores.count
                || context.coordinator.lastScoreColorScheme != routeColorScheme {
                context.coordinator.drawScoreColoredRoute(
                    on: mapView,
                    coordinates: selectedRoute.coords,
                    scores: scores,
                    colorScheme: routeColorScheme
                )
            }
        } else if context.coordinator.lastSegmentScoresCount > 0 {
            // Clear score overlay if disabled or no scores
            context.coordinator.clearScoreColoredRoute()
        }

        // Fit bounds
        if let req = fitBoundsRequest, context.coordinator.lastFitRequestNonce != req.nonce {
            context.coordinator.fitBounds(on: mapView, req: req)
            context.coordinator.lastFitRequestNonce = req.nonce
        }

        // Update markers
        if context.coordinator.lastMarkers != markers {
            context.coordinator.updateMarkers(on: mapView, markers: markers)
        }

        // Shade layer
        if context.coordinator.lastShadeNonce != shadeLayerData?.nonce {
            context.coordinator.drawShadeLayer(on: mapView, data: shadeLayerData)
            context.coordinator.lastShadeNonce = shadeLayerData?.nonce
        }
        // Crime layer
        if context.coordinator.lastCrimeNonce != crimeLayerData?.nonce {
            context.coordinator.drawCrimeLayer(on: mapView, data: crimeLayerData)
            context.coordinator.lastCrimeNonce = crimeLayerData?.nonce
        }
        if context.coordinator.lastBikeNonce != bikeLayerData?.nonce {
            context.coordinator.drawBikeLayer(on: mapView, data: bikeLayerData)
            context.coordinator.lastBikeNonce = bikeLayerData?.nonce
        }
        // Air quality layer
        if context.coordinator.lastAQINonce != aqiLayerData?.nonce {
            context.coordinator.drawAQILayer(on: mapView, data: aqiLayerData)
            context.coordinator.lastAQINonce = aqiLayerData?.nonce
        }
        if context.coordinator.lastRestStopNonce != restStopLayerData?.nonce {
            context.coordinator.drawRestStopLayer(on: mapView, data: restStopLayerData)
            context.coordinator.lastRestStopNonce = restStopLayerData?.nonce
        }
        if context.coordinator.lastAmenitiesNonce != amenitiesLayerData?.nonce {
            context.coordinator.drawAmenitiesLayer(on: mapView, data: amenitiesLayerData)
            context.coordinator.lastAmenitiesNonce = amenitiesLayerData?.nonce
        }
        let mapLayerSignature = context.coordinator.mapLayerSignature(mapLayerData, selectedFeatureID: selectedMapLayerFeatureID)
        if context.coordinator.lastMapLayerSignature != mapLayerSignature {
            context.coordinator.drawMapLayers(on: mapView, data: mapLayerData)
            context.coordinator.lastMapLayerSignature = mapLayerSignature
        }
        if context.coordinator.lastComfortCanvasNonce != comfortCanvasData?.nonce {
            context.coordinator.drawComfortCanvas(on: mapView, data: comfortCanvasData)
            context.coordinator.lastComfortCanvasNonce = comfortCanvasData?.nonce
        }

        // Traffic layer
        if mapView.isTrafficEnabled != trafficEnabled {
            mapView.isTrafficEnabled = trafficEnabled
        }

        context.coordinator.updatePhase4MapLayers(on: mapView)
    }

    private var effectiveMapStyleJSON: String {
        let base = colorScheme == .dark ? MapStyle.dark : mapStyleJSON
        return MapStyle.with(base: base, transit: transitEnabled, biking: bikingEnabled)
    }

    // MARK: - Coordinator
    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: BrightMapsMapView
        weak var mapView: GMSMapView?
        var mapLayerCoordinator: MapLayerCoordinator?

        var lastStyleJSON: String = ""
        var lastOverlaySignature: String = ""
        var lastCameraPosition: CameraPosition = .atlanta
        var lastRoutePolylines: [RoutePolyline] = []
        var lastTravelMode: TravelMode = .walking
        var lastFitRequestNonce: UUID? = nil
        var polylineSegments: [GMSPolyline] = []
        var gmsMarkerCache: [UUID: GMSMarker] = [:]
        var routePathMap: [UUID: GMSMutablePath] = [:]
        var simplifiedRouteCoords: [UUID: [CLLocationCoordinate2D]] = [:]
        var routeBoundsMap: [UUID: MapBounds] = [:]

        var etaMarkers: [GMSMarker] = []
        var lastShowRouteLabels: Bool = false

        var lastShadeNonce: UUID? = nil
        var lastCrimeNonce: UUID? = nil
        var lastBikeNonce: UUID? = nil
        var lastAQINonce: UUID? = nil
        var lastRestStopNonce: UUID? = nil
        var lastAmenitiesNonce: UUID? = nil
        var lastComfortCanvasNonce: UUID? = nil
        var lastMapLayerSignature: String = ""
        var shadeOverlays: [GMSPolygon] = []
        var crimeOverlays: [GMSCircle] = []
        var bikeOverlays: [GMSPolyline] = []
        var aqiOverlays: [GMSOverlay] = []
        var restStopMarkers: [GMSMarker] = []
        var amenitiesMarkers: [GMSMarker] = []
        var mapLayerOverlays: [GMSOverlay] = []
        var comfortMarkers: [GMSMarker] = []
        var comfortCanvasOverlay: GMSGroundOverlay? = nil
        var comfortCanvasTimer: Timer? = nil
        /// Maps each drawn GMSPolyline back to its route UUID for tap-to-switch support.
        var polylineToRouteId: [GMSPolyline: UUID] = [:]
        /// Score-colored route polylines (when useScoreColoring is enabled).
        var scoreColoredPolylines: [GMSPolyline] = []
        var lastScoreColorScheme: RouteColorScheme = .comfort
        var lastSegmentScoresCount: Int = 0
        var navigationOverlays: [GMSPolyline] = []
        var lastNavigationSignature: String = ""
        var lastRouteRevealStage: RouteRevealStage = .settled
        var lastPhase4RouteSignature: String = ""
        var lastLiveMapUpdateAt: Date = .distantPast
        var lastLiveMapCoordinate: CLLocationCoordinate2D?
        var lastLiveMapHeading: Double = 0
        var lastLiveStateSignature: String = ""
        private let selectedRouteCasingWidth: CGFloat = 7.0
        private let selectedRouteStrokeWidth: CGFloat = 4.4
        private let secondaryRouteCasingWidth: CGFloat = 5.8
        private let secondaryRouteStrokeWidth: CGFloat = 3.2

        init(_ parent: BrightMapsMapView) {
            self.parent = parent
        }

        private func routeStrokeWidth(selected: Bool) -> CGFloat {
            selected ? selectedRouteStrokeWidth : secondaryRouteStrokeWidth
        }

        private func routeCasingWidth(selected: Bool) -> CGFloat {
            selected ? selectedRouteCasingWidth : secondaryRouteCasingWidth
        }

        private func configureStreetPolyline(_ polyline: GMSPolyline) {
            // Google encoded route geometry already follows roads/paths; geodesic
            // rendering bends long segments into arcs and can look jagged.
            polyline.geodesic = false
        }

        func ensureMapLayerCoordinator(on mapView: GMSMapView) -> MapLayerCoordinator {
            if let coordinator = mapLayerCoordinator {
                coordinator.fallbackDelegate = self
                return coordinator
            }
            let coordinator = MapLayerCoordinator(
                mapView: mapView,
                parentVC: mapView.nearestViewController
            )
            coordinator.fallbackDelegate = self
            mapLayerCoordinator = coordinator
            return coordinator
        }

        func updatePhase4MapLayers(on mapView: GMSMapView) {
            guard let layerCoordinator = mapLayerCoordinator else { return }

            guard parent.isNavigationActive,
                  let selectedRoute = parent.routePolylines.first(where: { $0.isSelected }),
                  selectedRoute.coords.count >= 2 else {
                if lastPhase4RouteSignature != "inactive" {
                    layerCoordinator.clearNavigationRouteLayers()
                    layerCoordinator.clearUserPuck()
                    lastPhase4RouteSignature = "inactive"
                }
                return
            }

            let amenities: [AmenityPoint] = []
            let routeSignature = [
                selectedRoute.id.uuidString,
                "\(selectedRoute.stepSegments.count)",
                "\(selectedRoute.shadeSegments.count)",
                "\(selectedRoute.renderVersion)",
                "no-rest-overlay",
                "\(parent.travelMode.rawValue)"
            ].joined(separator: "|")

            if routeSignature != lastPhase4RouteSignature {
                let segments = RouteSegment.derived(from: selectedRoute)
                guard !segments.isEmpty, let destination = selectedRoute.coords.last else { return }
                let transitStops = parent.travelMode == .transit ? TransitStop.derived(from: selectedRoute) : []
                layerCoordinator.loadRoute(
                    segments: segments,
                    turnMarkers: selectedRoute.turnMarkers,
                    amenities: amenities,
                    shadowPolygons: [],
                    destinationCoordinate: destination,
                    transitStops: transitStops
                )
                lastPhase4RouteSignature = routeSignature
            }

            guard let location = parent.currentUserLocation else { return }
            let liveStateSignature = [
                routeSignature,
                "\(parent.navigationCurrentSegmentIndex)",
                "\(parent.navigationRemainingMinutes ?? -1)",
                String(format: "%.2f", parent.navigationRemainingDistanceMiles ?? -1),
                "\(parent.navigationTurnPreviewCoords.count)"
            ].joined(separator: "|")
            let elapsed = Date().timeIntervalSince(lastLiveMapUpdateAt)
            let movedMeters = lastLiveMapCoordinate?.distance(to: location.coordinate) ?? .greatestFiniteMagnitude
            let headingDelta = abs((parent.currentHeadingDegrees - lastLiveMapHeading + 540).truncatingRemainder(dividingBy: 360) - 180)
            guard liveStateSignature != lastLiveStateSignature
                    || elapsed >= 0.25 && (movedMeters >= 1.5 || headingDelta >= 3) else { return }
            lastLiveMapUpdateAt = Date()
            lastLiveMapCoordinate = location.coordinate
            lastLiveMapHeading = parent.currentHeadingDegrees
            lastLiveStateSignature = liveStateSignature

            let nearestIndex = nearestRouteCoordinateIndex(to: location.coordinate, in: selectedRoute.coords)
            let completed = Array(selectedRoute.coords.prefix(max(1, nearestIndex + 1)))
            let ahead = parent.navigationTurnPreviewCoords.isEmpty
                ? Array(selectedRoute.coords.dropFirst(nearestIndex).prefix(16))
                : parent.navigationTurnPreviewCoords
            let geometryRemainingMiles = remainingDistanceMiles(from: nearestIndex, along: selectedRoute.coords)
            let remainingMiles = parent.navigationRemainingDistanceMiles ?? geometryRemainingMiles
            let totalMiles = max(0.01, selectedRoute.coords.distanceMiles())
            let nearestDistanceMeters = location.coordinate.distance(to: selectedRoute.coords[nearestIndex])
            let shouldUseRemainingDistance = parent.isNavigationActive && nearestDistanceMeters <= 120
            let remainingRatio = shouldUseRemainingDistance
                ? min(1, max(0, geometryRemainingMiles / totalMiles))
                : 1
            let geometryRemainingMinutes = max(1, Int((Double(selectedRoute.durationMinutes) * remainingRatio).rounded(.up)))
            let remainingMinutes = max(1, parent.navigationRemainingMinutes ?? geometryRemainingMinutes)

            layerCoordinator.updateLiveState(
                coordinate: location.coordinate,
                heading: parent.currentHeadingDegrees,
                speedMPH: parent.currentSpeedMPH,
                completedCoordinates: completed,
                comfortScore: parent.navigationComfortScore,
                arrivalTime: Date().addingTimeInterval(TimeInterval(remainingMinutes * 60)),
                remainingMinutes: remainingMinutes,
                remainingMiles: remainingMiles,
                aheadCoordinates: ahead
            )
        }

        private func nearestRouteCoordinateIndex(to coordinate: CLLocationCoordinate2D, in route: [CLLocationCoordinate2D]) -> Int {
            guard !route.isEmpty else { return 0 }
            var bestIndex = 0
            var bestDistance = CLLocationDistance.greatestFiniteMagnitude
            for (index, routeCoordinate) in route.enumerated() {
                let distance = coordinate.distance(to: routeCoordinate)
                if distance < bestDistance {
                    bestDistance = distance
                    bestIndex = index
                }
            }
            return bestIndex
        }

        private func remainingDistanceMiles(from index: Int, along route: [CLLocationCoordinate2D]) -> Double {
            guard index < route.count - 1 else { return 0 }
            var meters: CLLocationDistance = 0
            for coordinateIndex in index..<(route.count - 1) {
                meters += route[coordinateIndex].distance(to: route[coordinateIndex + 1])
            }
            return meters / 1_609.344
        }
        
        // MARK: - Region Change Callback
        
        func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
            // Keep destination pins proportional to zoom.
            rescalePins(on: mapView)
            updateParentCameraPosition(position)

            // Report visible bounds for shadow/layer updates
            if let callback = parent.onRegionChanged {
                let visibleRegion = mapView.projection.visibleRegion()
                let bounds = MapBounds(
                    south: min(visibleRegion.farLeft.latitude, visibleRegion.nearLeft.latitude),
                    west: min(visibleRegion.farLeft.longitude, visibleRegion.nearRight.longitude),
                    north: max(visibleRegion.farRight.latitude, visibleRegion.nearRight.latitude),
                    east: max(visibleRegion.farRight.longitude, visibleRegion.nearLeft.longitude)
                )
                callback(bounds)
            }
        }

        func mapView(_ mapView: GMSMapView, didChange position: GMSCameraPosition) {
            updateParentCameraPosition(position)
        }

        private func updateParentCameraPosition(_ position: GMSCameraPosition) {
            let nextPosition = CameraPosition(
                latitude: position.target.latitude,
                longitude: position.target.longitude,
                zoom: position.zoom,
                bearing: position.bearing,
                viewingAngle: position.viewingAngle
            )
            lastCameraPosition = nextPosition
            guard parent.cameraPosition != nextPosition else { return }
            DispatchQueue.main.async {
                self.parent.cameraPosition = nextPosition
            }
        }

        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
            if gesture {
                DispatchQueue.main.async {
                    self.parent.onUserGestureStart?()
                }
            }
        }

        // MARK: Multi-route polylines
        func drawRoutePolylines(on mapView: GMSMapView, routes: [RoutePolyline], travelMode: TravelMode) {
            polylineSegments.forEach { $0.map = nil }
            polylineSegments = []
            comfortMarkers.forEach { $0.map = nil }
            comfortMarkers = []
            routePathMap = [:]
            simplifiedRouteCoords = [:]
            routeBoundsMap = [:]
            polylineToRouteId = [:]
            // Draw unselected first (lower z), selected last (higher z)
            let sorted = routes.sorted { !$0.isSelected && $1.isSelected }
            for route in sorted {
                guard route.coords.count >= 2 else { continue }
                if travelMode == .walking,
                   !route.isSelected,
                   parent.routeRevealStage == .settled,
                   route.routeType == .fastest,
                   routes.contains(where: { $0.isSelected && $0.routeType != .fastest }) {
                    continue
                }
                let path = GMSMutablePath()
                route.coords.forEach { path.add($0) }

                // Store path for tap hit-testing
                routePathMap[route.id] = path
                simplifiedRouteCoords[route.id] = simplifyRoute(route.coords, toleranceMeters: 5)
                routeBoundsMap[route.id] = bounds(for: route.coords)

                if !route.isSelected {
                    drawSecondaryRouteLine(on: mapView, route: route, path: path, zIndex: 2)

                } else {
                    // ── Selected route: mode-specific premium styling ────────────────────

                    switch travelMode {

                    // ── WALKING ──────────────────────────────────────────────────────────
                    case .walking:
                        if parent.isNavigationActive {
                            let casing = GMSPolyline(path: path)
                            casing.strokeWidth = routeCasingWidth(selected: true)
                            casing.strokeColor = UIColor.white.withAlphaComponent(0.72)
                            configureStreetPolyline(casing)
                            casing.zIndex = 9
                            casing.map = mapView
                            polylineSegments.append(casing)
                            polylineToRouteId[casing] = route.id

                            drawWalkingShadeSegments(on: mapView, route: route, fallbackPath: path, zIndex: 10)
                        } else {
                            if parent.routeRevealStage == .fastestOnly && route.routeType != .fastest {
                                continue
                            }

                            drawWalkingComfortRibbon(on: mapView, route: route, fallbackPath: path)
                        }

                    // ── BICYCLING ─────────────────────────────────────────────────────────
                    case .bicycling:
                        let casing = GMSPolyline(path: path)
                        casing.strokeWidth = routeCasingWidth(selected: true)
                        casing.strokeColor = UIColor.white.withAlphaComponent(0.74)
                        configureStreetPolyline(casing)
                        casing.zIndex = 9
                        casing.map = mapView
                        polylineSegments.append(casing)
                        polylineToRouteId[casing] = route.id

                        if route.hasUsableShadeSegments {
                            drawWalkingShadeSegments(on: mapView, route: route, fallbackPath: path, zIndex: 10)
                            continue
                        }

                        drawFullRouteBase(
                            on: mapView,
                            route: route,
                            path: path,
                            color: UIColor(hex: "#059669"),
                            zIndex: 10
                        )

                        if !route.stepSegments.isEmpty {
                            for segment in route.stepSegments {
                                guard segment.coords.count >= 2 else { continue }
                                let segmentPath = GMSMutablePath()
                                segment.coords.forEach { segmentPath.add($0) }
                                let segmentLine = GMSPolyline(path: segmentPath)
                                segmentLine.strokeWidth = routeStrokeWidth(selected: true)
                                segmentLine.strokeColor = infrastructureSegmentColor(
                                    for: segment.stepType,
                                    travelMode: .bicycling,
                                    fallback: UIColor(hex: "#059669")
                                )
                                configureStreetPolyline(segmentLine)
                                segmentLine.zIndex = 11
                                segmentLine.isTappable = true
                                segmentLine.map = mapView
                                polylineSegments.append(segmentLine)
                                polylineToRouteId[segmentLine] = route.id
                            }
                        }

                    // ── TRANSIT ───────────────────────────────────────────────────────────
                    case .transit:
                        let casing = GMSPolyline(path: path)
                        casing.strokeWidth = routeCasingWidth(selected: true)
                        casing.strokeColor = UIColor.white.withAlphaComponent(0.74)
                        configureStreetPolyline(casing)
                        casing.zIndex = 9
                        casing.map = mapView
                        polylineSegments.append(casing)
                        polylineToRouteId[casing] = route.id

                        if route.hasUsableShadeSegments {
                            drawWalkingShadeSegments(on: mapView, route: route, fallbackPath: path, zIndex: 10)
                            continue
                        }

                        drawFullRouteBase(
                            on: mapView,
                            route: route,
                            path: path,
                            color: route.transitLineColor.map { UIColor($0) } ?? UIColor(hex: "#123D2B"),
                            zIndex: 10
                        )

                        if !route.stepSegments.isEmpty {
                            for segment in route.stepSegments {
                                guard segment.coords.count >= 2 else { continue }
                                let segPath = GMSMutablePath()
                                segment.coords.forEach { segPath.add($0) }
                                let segLine = GMSPolyline(path: segPath)
                                segLine.strokeWidth = routeStrokeWidth(selected: true)
                                segLine.strokeColor = segment.hexColor.map { UIColor(hex: $0) }
                                    ?? UIColor(hex: "#123D2B")
                                configureStreetPolyline(segLine)
                                segLine.zIndex = 11
                                segLine.map = mapView
                                polylineSegments.append(segLine)
                                polylineToRouteId[segLine] = route.id
                            }
                        }
                    }
                }
            }
            polylineSegments.forEach { $0.isTappable = true }
        }

        private func drawSecondaryRouteLine(on mapView: GMSMapView, route: RoutePolyline, path: GMSMutablePath, zIndex: Int32) {
            let casingLine = GMSPolyline(path: path)
            casingLine.strokeWidth = routeCasingWidth(selected: false)
            casingLine.strokeColor = UIColor.white.withAlphaComponent(0.86)
            configureStreetPolyline(casingLine)
            casingLine.zIndex = zIndex - 1
            casingLine.map = mapView
            polylineSegments.append(casingLine)
            polylineToRouteId[casingLine] = route.id

            let innerLine = GMSPolyline(path: path)
            innerLine.strokeWidth = routeStrokeWidth(selected: false)
            innerLine.strokeColor = UIColor(hex: "#6B7280").withAlphaComponent(0.86)
            configureStreetPolyline(innerLine)
            innerLine.zIndex = zIndex
            innerLine.isTappable = true
            innerLine.map = mapView
            polylineSegments.append(innerLine)
            polylineToRouteId[innerLine] = route.id
        }

        /// Segment intelligence can arrive before every segment has been
        /// enriched. Keep a complete route stroke underneath those overlays so
        /// a partial shade/infrastructure response can never collapse the
        /// visible route to a short stub.
        private func drawFullRouteBase(
            on mapView: GMSMapView,
            route: RoutePolyline,
            path: GMSMutablePath,
            color: UIColor,
            zIndex: Int32
        ) {
            let line = GMSPolyline(path: path)
            line.strokeWidth = routeStrokeWidth(selected: route.isSelected)
            line.strokeColor = color
            configureStreetPolyline(line)
            line.zIndex = zIndex
            line.isTappable = true
            line.map = mapView
            polylineSegments.append(line)
            polylineToRouteId[line] = route.id
        }

        private func drawWalkingComfortRibbon(on mapView: GMSMapView, route: RoutePolyline, fallbackPath: GMSMutablePath) {
            let revealStage = parent.routeRevealStage
            let isFastestGhost = !route.isSelected && route.routeType == .fastest && revealStage != .settled

            let casing = GMSPolyline(path: fallbackPath)
            casing.strokeWidth = routeCasingWidth(selected: route.isSelected)
            casing.strokeColor = UIColor.white.withAlphaComponent(route.isSelected ? 0.74 : 0.86)
            configureStreetPolyline(casing)
            casing.zIndex = route.isSelected ? 9 : 3
            casing.map = mapView
            polylineSegments.append(casing)
            polylineToRouteId[casing] = route.id

            if isFastestGhost {
                let ghost = GMSPolyline(path: fallbackPath)
                ghost.strokeWidth = routeStrokeWidth(selected: false)
                ghost.strokeColor = UIColor(hex: "#6B7280").withAlphaComponent(revealStage == .fastestOnly ? 0.88 : 0.58)
                configureStreetPolyline(ghost)
                ghost.zIndex = 4
                ghost.map = mapView
                polylineSegments.append(ghost)
                polylineToRouteId[ghost] = route.id
                return
            }

            guard hasUsableDataForCurrentMode(route) else {
                #if DEBUG
                print("[ShadeDebug] drawWalkingComfortRibbon FALLBACK (green) route=\(route.id) mode=\(parent.routeLineDisplayMode) shadeSegments=\(route.shadeSegments.count) shadeDataTier=\(route.shadeDataTier) elevationPoints=\(route.elevationProfile.count)")
                #endif
                if parent.routeLineDisplayMode == .stress {
                    drawNeutralStressFallback(
                        on: mapView,
                        route: route,
                        path: fallbackPath,
                        strokeWidth: routeStrokeWidth(selected: route.isSelected),
                        zIndex: route.isSelected ? 11 : 4
                    )
                    return
                }
                drawUnverifiedWalkingLine(
                    on: mapView,
                    route: route,
                    path: fallbackPath,
                    strokeWidth: routeStrokeWidth(selected: route.isSelected),
                    zIndex: route.isSelected ? 11 : 4
                )
                return
            }

            if drawColoredRouteSegments(
                on: mapView,
                route: route,
                strokeWidth: routeStrokeWidth(selected: route.isSelected),
                zIndex: route.isSelected ? 11 : 4
            ) {
                comfortMarkers.forEach { marker in
                    marker.map = mapView
                }
                return
            }
            #if DEBUG
            print("[ShadeDebug] drawWalkingComfortRibbon drawColoredRouteSegments RETURNED FALSE, falling back to green route=\(route.id)")
            #endif
            drawUnverifiedWalkingLine(
                on: mapView,
                route: route,
                path: fallbackPath,
                strokeWidth: routeStrokeWidth(selected: route.isSelected),
                zIndex: route.isSelected ? 11 : 4
            )
        }

        private func hasUsableDataForCurrentMode(_ route: RoutePolyline) -> Bool {
            switch parent.routeLineDisplayMode {
            case .elevation: return route.elevationProfile.count >= 2
            case .stress: return !(route.pathQuality?.stressSegments.isEmpty ?? true)
            case .shade: return route.hasUsableShadeSegments
            }
        }

        /// Draws the route line colored per the active display mode (shade
        /// type, elevation, or traffic stress). Returns false if the relevant
        /// data is missing, so callers can fall back to a plain single-color line.
        private func drawColoredRouteSegments(
            on mapView: GMSMapView,
            route: RoutePolyline,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) -> Bool {
            switch parent.routeLineDisplayMode {
            case .elevation:
                return drawAuthoritativeRouteElevationSegments(
                    on: mapView, route: route, strokeWidth: strokeWidth, zIndex: zIndex
                )
            case .stress:
                return drawAuthoritativeRouteStressSegments(
                    on: mapView, route: route, strokeWidth: strokeWidth, zIndex: zIndex
                )
            case .shade:
                return drawAuthoritativeRouteShadeSegments(
                    on: mapView, route: route, strokeWidth: strokeWidth, zIndex: zIndex
                )
            }
        }

        private func drawWalkingShadeSegments(on mapView: GMSMapView, route: RoutePolyline, fallbackPath: GMSMutablePath, zIndex: Int32) {
            guard hasUsableDataForCurrentMode(route) else {
                if parent.routeLineDisplayMode == .stress {
                    drawNeutralStressFallback(
                        on: mapView,
                        route: route,
                        path: fallbackPath,
                        strokeWidth: routeStrokeWidth(selected: route.isSelected),
                        zIndex: zIndex
                    )
                    return
                }
                drawUnverifiedWalkingLine(
                    on: mapView,
                    route: route,
                    path: fallbackPath,
                    strokeWidth: routeStrokeWidth(selected: route.isSelected),
                    zIndex: zIndex
                )
                return
            }

            if drawColoredRouteSegments(
                on: mapView,
                route: route,
                strokeWidth: routeStrokeWidth(selected: route.isSelected),
                zIndex: zIndex
            ) {
                return
            }
            drawUnverifiedWalkingLine(
                on: mapView,
                route: route,
                path: fallbackPath,
                strokeWidth: routeStrokeWidth(selected: route.isSelected),
                zIndex: zIndex
            )
        }

        @discardableResult
        private func drawAuthoritativeRouteShadeSegments(
            on mapView: GMSMapView,
            route: RoutePolyline,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) -> Bool {
            guard route.coords.count >= 2, !route.shadeSegments.isEmpty else { return false }

            #if DEBUG
            let rawTypes = route.shadeSegments.map { "\($0.shadeType ?? "nil")/\($0.shadeSource ?? "nil")" }
            let rangeSample = route.shadeSegments.prefix(5).map { "[\($0.startPct.map { String(format: "%.3f", $0) } ?? "nil"),\($0.endPct.map { String(format: "%.3f", $0) } ?? "nil")]" }
            print("[ShadeDebug] drawAuthoritativeRouteShadeSegments route=\(route.id) segCount=\(route.shadeSegments.count) rawTypeSourcePairs=\(rawTypes) rangeSample=\(rangeSample)")
            #endif

            var cumulative = [0.0]
            for pair in zip(route.coords, route.coords.dropFirst()) {
                cumulative.append(cumulative.last! + pair.0.distance(to: pair.1))
            }
            guard let totalDistance = cumulative.last, totalDistance > 0 else { return false }

            var groups: [(type: ShadeType, coordinates: [CLLocationCoordinate2D])] = []
            for index in 0..<(route.coords.count - 1) {
                let midpointFraction = ((cumulative[index] + cumulative[index + 1]) * 0.5) / totalDistance
                let segment = shadeSegment(for: midpointFraction, in: route.shadeSegments)
                let shadeType = segment.map { ShadeType.from($0.effectiveShadeSource) } ?? .unknown

                if groups.last?.type == shadeType {
                    groups[groups.count - 1].coordinates.append(route.coords[index + 1])
                } else {
                    groups.append((shadeType, [route.coords[index], route.coords[index + 1]]))
                }
            }

            #if DEBUG
            let typeCounts = Dictionary(grouping: groups, by: \.type).mapValues { $0.count }
            print("[ShadeDebug] drawAuthoritativeRouteShadeSegments route=\(route.id) groupCount=\(groups.count) typeCounts=\(typeCounts)")
            #endif
            for group in groups {
                let path = GMSMutablePath()
                group.coordinates.forEach { path.add($0) }
                let line = GMSPolyline(path: path)
                line.strokeWidth = max(secondaryRouteStrokeWidth, strokeWidth)
                line.strokeColor = shadeTypeUIColor(for: group.type)
                configureStreetPolyline(line)
                line.zIndex = zIndex
                line.isTappable = true
                line.map = mapView
                polylineSegments.append(line)
                polylineToRouteId[line] = route.id
            }
            return true
        }

        /// Route-line color by shade TYPE — green for tree canopy, blue for
        /// building shade, teal where both overlap, red where exposed. Chosen
        /// over the earlier shade-LEVEL gradient (red→amber→green by amount)
        /// because that scheme never showed *why* a segment was shaded, and
        /// pushed anything under 30% local shade to solid red regardless of
        /// source — on a route with a modest overall shade average, most
        /// individual segments legitimately fall under that line, which made
        /// the map look far more "red" than the route's shade % suggested.
        private func shadeTypeUIColor(for type: ShadeType) -> UIColor {
            UIColor(type.mapPolylineColor)
        }

        /// Route-line color for elevation display mode: green climbing, red
        /// descending, grey within the flat threshold. Looks ahead/behind the
        /// segment midpoint by a small distance window so the bucket reflects
        /// local terrain trend rather than jittering point-to-point.
        private func drawAuthoritativeRouteElevationSegments(
            on mapView: GMSMapView,
            route: RoutePolyline,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) -> Bool {
            guard route.coords.count >= 2, route.elevationProfile.count >= 2 else {
                #if DEBUG
                print("[ShadeDebug] drawAuthoritativeRouteElevationSegments BAIL route=\(route.id) coords=\(route.coords.count) elevationPoints=\(route.elevationProfile.count)")
                #endif
                return false
            }
            let profile = route.elevationProfile.sorted { $0.pointIndex < $1.pointIndex }

            var cumulative = [0.0]
            for pair in zip(route.coords, route.coords.dropFirst()) {
                cumulative.append(cumulative.last! + pair.0.distance(to: pair.1))
            }
            guard let totalDistance = cumulative.last, totalDistance > 0 else { return false }
            #if DEBUG
            let elevValues = profile.map(\.elevationMeters)
            print("[ShadeDebug] drawAuthoritativeRouteElevationSegments route=\(route.id) profileCount=\(profile.count) elevMin=\(elevValues.min() ?? -1) elevMax=\(elevValues.max() ?? -1) totalDistanceM=\(totalDistance)")
            #endif

            func elevationMeters(atFraction fraction: Double) -> Double {
                let idx = min(profile.count - 1, max(0, Int((fraction * Double(profile.count - 1)).rounded())))
                return profile[idx].elevationMeters
            }

            let flatThresholdFt = 10.0
            let windowFraction = 0.015

            var groups: [(bucket: Int, coordinates: [CLLocationCoordinate2D])] = []
            for index in 0..<(route.coords.count - 1) {
                let midFraction = ((cumulative[index] + cumulative[index + 1]) * 0.5) / totalDistance
                let beforeFraction = max(0, midFraction - windowFraction)
                let afterFraction = min(1, midFraction + windowFraction)
                let deltaFt = (elevationMeters(atFraction: afterFraction) - elevationMeters(atFraction: beforeFraction)) * 3.28084
                let bucket = deltaFt > flatThresholdFt ? 1 : (deltaFt < -flatThresholdFt ? -1 : 0)

                if groups.last?.bucket == bucket {
                    groups[groups.count - 1].coordinates.append(route.coords[index + 1])
                } else {
                    groups.append((bucket, [route.coords[index], route.coords[index + 1]]))
                }
            }

            #if DEBUG
            let bucketCounts = Dictionary(grouping: groups, by: \.bucket).mapValues { $0.count }
            print("[ShadeDebug] drawAuthoritativeRouteElevationSegments route=\(route.id) groupCount=\(groups.count) bucketCounts=\(bucketCounts)")
            #endif
            for group in groups {
                let path = GMSMutablePath()
                group.coordinates.forEach { path.add($0) }
                let line = GMSPolyline(path: path)
                line.strokeWidth = max(secondaryRouteStrokeWidth, strokeWidth)
                line.strokeColor = elevationBucketUIColor(group.bucket)
                configureStreetPolyline(line)
                line.zIndex = zIndex
                line.isTappable = true
                line.map = mapView
                polylineSegments.append(line)
                polylineToRouteId[line] = route.id
            }
            return true
        }

        private func elevationBucketUIColor(_ bucket: Int) -> UIColor {
            switch bucket {
            case 1: return UIColor(hex: "#1A6E3A")
            case -1: return UIColor(hex: "#E2483D")
            default: return UIColor(hex: "#9CA3AF")
            }
        }

        /// Route-line color for traffic-stress display mode: the backend's
        /// path_quality.stress_segments already arrive as pct ranges + a
        /// resolved tier (1 calm ... 4 hostile) — no client-side stress
        /// computation happens here (CLAUDE.md §3.1, tiers/labels only).
        /// Mirrors drawAuthoritativeRouteShadeSegments's structure since these
        /// segments carry explicit start_pct/end_pct just like RouteShadeSegment.
        @discardableResult
        private func drawAuthoritativeRouteStressSegments(
            on mapView: GMSMapView,
            route: RoutePolyline,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) -> Bool {
            guard route.coords.count >= 2,
                  let segments = route.pathQuality?.stressSegments, !segments.isEmpty else { return false }

            var cumulative = [0.0]
            for pair in zip(route.coords, route.coords.dropFirst()) {
                cumulative.append(cumulative.last! + pair.0.distance(to: pair.1))
            }
            guard let totalDistance = cumulative.last, totalDistance > 0 else { return false }

            var groups: [(tier: Int, coordinates: [CLLocationCoordinate2D])] = []
            for index in 0..<(route.coords.count - 1) {
                let midpointFraction = ((cumulative[index] + cumulative[index + 1]) * 0.5) / totalDistance
                let tier = stressTier(for: midpointFraction, in: segments) ?? 1

                if groups.last?.tier == tier {
                    groups[groups.count - 1].coordinates.append(route.coords[index + 1])
                } else {
                    groups.append((tier, [route.coords[index], route.coords[index + 1]]))
                }
            }

            for group in groups {
                let path = GMSMutablePath()
                group.coordinates.forEach { path.add($0) }
                let line = GMSPolyline(path: path)
                line.strokeWidth = max(secondaryRouteStrokeWidth, strokeWidth)
                line.strokeColor = stressTierUIColor(group.tier)
                configureStreetPolyline(line)
                line.zIndex = zIndex
                line.isTappable = true
                line.map = mapView
                polylineSegments.append(line)
                polylineToRouteId[line] = route.id
            }
            return true
        }

        /// Mirrors RouteLineDisplayMode.stress's legendEntries in AppState.swift
        /// (Color, not UIColor, there) — kept as a separate literal rather than
        /// bridged from SwiftUI.Color, matching how shadeTypeUIColor/
        /// elevationBucketUIColor already duplicate their legend hex values here.
        private func stressTierUIColor(_ tier: Int) -> UIColor {
            switch tier {
            case 1: return UIColor(hex: "#2D6A4F")
            case 2: return UIColor(hex: "#A3B18A")
            case 3: return UIColor(hex: "#D9A441")
            default: return UIColor(hex: "#E2483D")   // tier 4 (hostile) and any unexpected value
            }
        }

        /// Draws a single neutral gray line for the whole route when no
        /// path_quality data is available. Deliberately distinct from
        /// drawUnverifiedWalkingLine's green "unverified" fallback used by
        /// shade/elevation — green would visually collide with tier 1 "Calm"
        /// in the stress legend, implying a comfort read we don't have.
        private func drawNeutralStressFallback(
            on mapView: GMSMapView,
            route: RoutePolyline,
            path: GMSMutablePath,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) {
            let line = GMSPolyline(path: path)
            line.strokeWidth = strokeWidth
            line.strokeColor = UIColor(hex: "#9CA3AF").withAlphaComponent(route.isSelected ? 0.88 : 0.54)
            configureStreetPolyline(line)
            line.zIndex = zIndex
            line.isTappable = true
            line.map = mapView
            polylineSegments.append(line)
            polylineToRouteId[line] = route.id
        }

        private func stressTier(
            for routeFraction: Double,
            in segments: [RoutePathQuality.StressSegment]
        ) -> Int? {
            let ranged = segments.map { segment in
                (segment, min(segment.startPct, segment.endPct)...max(segment.startPct, segment.endPct))
            }
            guard !ranged.isEmpty else { return nil }
            return ranged.min { lhs, rhs in
                distance(from: routeFraction, to: lhs.1) < distance(from: routeFraction, to: rhs.1)
            }?.0.tier
        }

        private func shadeSegment(
            for routeFraction: Double,
            in segments: [RouteShadeSegment]
        ) -> RouteShadeSegment? {
            let ranged = segments.compactMap { segment -> (RouteShadeSegment, ClosedRange<Double>)? in
                guard let start = segment.startPct, let end = segment.endPct else { return nil }
                return (segment, min(start, end)...max(start, end))
            }
            if !ranged.isEmpty {
                return ranged.min { lhs, rhs in
                    distance(from: routeFraction, to: lhs.1) < distance(from: routeFraction, to: rhs.1)
                }?.0
            }
            // The primary route-computation path never sends start_pct/end_pct
            // (only the graph-based comfort router does), so this is the path
            // actually used for most routes. Segments vary widely in length_m —
            // splitting the route evenly by segment COUNT put color boundaries
            // at the wrong physical location. Use each segment's own reported
            // length instead, which every backend path does provide.
            guard !segments.isEmpty else { return nil }
            let totalLength = segments.reduce(0.0) { $0 + max(0.0, $1.lengthMeters ?? 0) }
            guard totalLength > 0 else {
                let index = min(segments.count - 1, max(0, Int((routeFraction * Double(segments.count)).rounded(.down))))
                return segments[index]
            }
            var cumulative = 0.0
            for segment in segments {
                cumulative += max(0.0, segment.lengthMeters ?? 0)
                if routeFraction <= cumulative / totalLength {
                    return segment
                }
            }
            return segments.last
        }

        private func distance(from value: Double, to range: ClosedRange<Double>) -> Double {
            if range.contains(value) { return 0 }
            return value < range.lowerBound ? range.lowerBound - value : value - range.upperBound
        }

        private func isProtectedBikeSegment(_ type: String) -> Bool {
            type == "protected_lane" || type == "bike_trail" || type == "bike_path"
        }

        private func infrastructureSegmentColor(for type: String, travelMode: TravelMode, fallback: UIColor) -> UIColor {
            let normalized = type.lowercased()
            switch travelMode {
            case .bicycling:
                if isProtectedBikeSegment(normalized) || normalized.contains("cycleway") || normalized.contains("track") {
                    return UIColor(hex: "#1C3A2B").withAlphaComponent(0.96)
                }
                if normalized.contains("bike") || normalized.contains("lane") {
                    return UIColor(hex: "#84CC16").withAlphaComponent(0.94)
                }
                return UIColor(hex: "#D4A843").withAlphaComponent(0.86)
            case .walking:
                if normalized.contains("sidewalk")
                    || normalized.contains("footway")
                    || normalized.contains("crossing")
                    || normalized.contains("path") {
                    return UIColor(hex: "#0F6E56").withAlphaComponent(0.94)
                }
                return UIColor(hex: "#BA7517").withAlphaComponent(0.82)
            case .transit:
                return fallback
            }
        }

        private func shadeSample(for route: RoutePolyline, index: Int, total: Int, fallback: Double) -> Double {
            if let segment = shadeSegmentSample(for: route, index: index, total: total) {
                return max(0.0, min(1.0, segment.shadePercent / 100.0))
            }
            return fallback
        }

        private func shadeSegmentSample(for route: RoutePolyline, index: Int, total: Int) -> RouteShadeSegment? {
            guard route.hasUsableShadeSegments else { return nil }
            guard !route.shadeSegments.isEmpty else { return nil }
            let mappedIndex = total <= 1
                ? 0
                : Int((Double(index) / Double(total - 1)) * Double(max(0, route.shadeSegments.count - 1)))
            let clampedIndex = min(max(mappedIndex, 0), route.shadeSegments.count - 1)
            let segment = route.shadeSegments[clampedIndex]
            guard segment.confidenceScore >= 0.20 else { return nil }
            return segment
        }

        private func drawUnverifiedWalkingLine(
            on mapView: GMSMapView,
            route: RoutePolyline,
            path: GMSMutablePath,
            strokeWidth: CGFloat,
            zIndex: Int32
        ) {
            if !route.stepSegments.isEmpty {
                for segment in route.stepSegments {
                    guard segment.coords.count >= 2 else { continue }
                    let segmentPath = GMSMutablePath()
                    segment.coords.forEach { segmentPath.add($0) }
                    let segmentLine = GMSPolyline(path: segmentPath)
                    segmentLine.strokeWidth = strokeWidth
                    segmentLine.strokeColor = infrastructureSegmentColor(
                        for: segment.stepType,
                        travelMode: .walking,
                        fallback: UIColor(hex: "#1F6F4A")
                    )
                    configureStreetPolyline(segmentLine)
                    segmentLine.zIndex = zIndex
                    segmentLine.isTappable = true
                    segmentLine.map = mapView
                    polylineSegments.append(segmentLine)
                    polylineToRouteId[segmentLine] = route.id
                }
                return
            }
            let line = GMSPolyline(path: path)
            line.strokeWidth = strokeWidth
            line.strokeColor = UIColor(hex: "#1F6F4A").withAlphaComponent(route.isSelected ? 0.88 : 0.54)
            configureStreetPolyline(line)
            line.zIndex = zIndex
            line.isTappable = true
            line.map = mapView
            polylineSegments.append(line)
            polylineToRouteId[line] = route.id
        }

        private func makeComfortMarker(at coordinate: CLLocationCoordinate2D, symbol: String, tint: UIColor, label: String) -> GMSMarker {
            let marker = GMSMarker(position: coordinate)
            marker.iconView = comfortMarkerView(symbol: symbol, tint: tint)
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.title = label
            marker.zIndex = 30
            return marker
        }

        private func comfortMarkerView(symbol: String, tint: UIColor) -> UIView {
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
            container.backgroundColor = .clear

            let base = UIView(frame: container.bounds)
            base.layer.cornerRadius = 17
            base.layer.masksToBounds = true
            base.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.96)
            container.addSubview(base)

            let ring = UIView(frame: container.bounds.insetBy(dx: 1.5, dy: 1.5))
            ring.layer.cornerRadius = 15.5
            ring.layer.borderColor = tint.withAlphaComponent(0.36).cgColor
            ring.layer.borderWidth = 1
            ring.backgroundColor = tint.withAlphaComponent(0.16)
            container.addSubview(ring)

            let image = UIImageView(image: UIImage(systemName: symbol))
            image.tintColor = tint
            image.contentMode = .scaleAspectFit
            image.frame = container.bounds.insetBy(dx: 9, dy: 9)
            container.addSubview(image)

            return container
        }

        func drawNavigationOverlays(on mapView: GMSMapView, routes: [RoutePolyline]) {
            navigationOverlays.forEach { $0.map = nil }
            navigationOverlays = []

            guard parent.isNavigationActive,
                  let selectedRoute = routes.first(where: { $0.isSelected }),
                  selectedRoute.coords.count >= 2 else { return }

            if parent.navigationRerouting {
                let ghostPath = GMSMutablePath()
                selectedRoute.coords.forEach { ghostPath.add($0) }

                let ghost = GMSPolyline(path: ghostPath)
                ghost.strokeWidth = 5
                ghost.strokeColor = UIColor(hex: "#94A3B8").withAlphaComponent(0.9)
                ghost.geodesic = true
                ghost.zIndex = 8
                let dashOn = GMSStrokeStyle.solidColor(UIColor(hex: "#94A3B8").withAlphaComponent(0.9))
                let dashOff = GMSStrokeStyle.solidColor(.clear)
                ghost.spans = stride(from: 0, to: max(1, selectedRoute.coords.count - 1), by: 1).map { idx in
                    idx.isMultiple(of: 2)
                        ? GMSStyleSpan(style: dashOn, segments: 2)
                        : GMSStyleSpan(style: dashOff, segments: 2)
                }
                ghost.map = mapView
                navigationOverlays.append(ghost)
            }

        }

        private func shadeColor(for shadeLevel: Double) -> UIColor {
            let t = max(0, min(1, shadeLevel))
            // 3-stop gradient: deep green (full shade) → golden yellow (partial) → orange (full sun)
            if t >= 0.5 {
                let f = CGFloat((t - 0.5) * 2.0)
                return UIColor(
                    red:   lerpC(244, 27, f) / 255,
                    green: lerpC(208, 67, f) / 255,
                    blue:  lerpC(63,  50, f) / 255,
                    alpha: 1
                )
            } else {
                let f = CGFloat(t * 2.0)
                return UIColor(
                    red:   lerpC(230, 244, f) / 255,
                    green: lerpC(126, 208, f) / 255,
                    blue:  lerpC(34,  63,  f) / 255,
                    alpha: 1
                )
            }
        }

        private func lerpC(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
            a + (b - a) * t
        }

        private func trafficDisplayColor(hex: String?, ratio: Double = 1.0) -> UIColor {
            switch hex {
            case "#22C55E": return UIColor(hex: "#16A34A")
            case "#F59E0B": return UIColor(hex: "#F59E0B")
            case "#EF4444": return UIColor(hex: "#EF4444")
            case "#7F1D1D": return UIColor(hex: "#7F1D1D")
            case .some(let value): return UIColor(hex: value)
            case .none:
                switch ratio {
                case ..<1.12: return UIColor(hex: "#16A34A")
                case ..<1.32: return UIColor(hex: "#F59E0B")
                case ..<1.65: return UIColor(hex: "#EF4444")
                default:      return UIColor(hex: "#7F1D1D")
                }
            }
        }

        // MARK: ETA Markers
        func updateETAMarkers(on mapView: GMSMapView, routes: [RoutePolyline], showRouteLabels: Bool, travelMode: TravelMode) {
            etaMarkers.forEach { $0.map = nil }
            etaMarkers = []
            guard showRouteLabels else { return }

            // Stagger pill positions along each route to prevent overlap.
            // Selected route gets the earliest position so it's never obscured.
            let fractions: [Double] = [0.38, 0.57, 0.73]
            let sortedRoutes = routes.sorted { $0.isSelected && !$1.isSelected }

            // "Shade Route" must go to whichever route is actually most shaded,
            // not whichever route the backend generated with shade-seeking intent —
            // those can diverge (e.g. a "direct" route that happens to pass through
            // more canopy than the dedicated shade route).
            let mostShadedRouteID = routes.filter { $0.shadeScore > 0 }
                .max(by: { $0.shadeScore < $1.shadeScore })?.id

            for (idx, route) in sortedRoutes.enumerated() {
                guard route.coords.count >= 2, route.durationMinutes > 0 else { continue }
                let fraction = idx < fractions.count ? fractions[idx] : fractions.last!
                let coordIdx = min(Int(Double(route.coords.count - 1) * fraction), route.coords.count - 1)
                let markerCoord = route.coords[coordIdx]

                let marker = GMSMarker(position: markerCoord)
                marker.iconView = makeETAPillView(for: route, travelMode: travelMode, index: idx, isMostShaded: route.id == mostShadedRouteID)
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.isFlat = true
                marker.zIndex = 20
                marker.userData = route.id  // enables tap-to-switch-route
                marker.map = mapView
                etaMarkers.append(marker)
            }
        }

        private func makeETAPillView(for route: RoutePolyline, travelMode: TravelMode, index: Int, isMostShaded: Bool) -> UIView {
            let durationText = route.durationMinutes.formattedDuration
            let shadeText = "\(Int(route.shadeScore.rounded()))% shade"
            let label = route.routeName.isEmpty ? routeMapLabel(for: route, travelMode: travelMode, isMostShaded: isMostShaded) : route.routeName
            let detailText = (route.shadeScore > 0)
                ? "\(label) · \(shadeText)"
                : label
            let backgroundColor = route.isSelected
                ? UIColor(hex: "#1A6E3A").withAlphaComponent(0.98)
                : UIColor(hex: "#6B7280").withAlphaComponent(0.96)
            let foregroundColor = UIColor.white

            let durationFont = UIFont.systemFont(ofSize: route.isSelected ? 12 : 11, weight: .bold)
            let detailFont = UIFont.systemFont(ofSize: route.isSelected ? 9.5 : 9, weight: .regular)
            let durationSize = (durationText as NSString).size(withAttributes: [.font: durationFont])
            let detailSize = (detailText as NSString).size(withAttributes: [.font: detailFont])

            let hPad: CGFloat = route.isSelected ? 10 : 8
            let pillW = min(140, max(62, max(durationSize.width, detailSize.width) + hPad * 2))
            let pillH: CGFloat = route.isSelected ? 36 : 33

            let container = UIView(frame: CGRect(x: 0, y: 0, width: pillW, height: pillH))
            container.backgroundColor = backgroundColor
            container.layer.cornerRadius = 8
            container.layer.masksToBounds = false
            // Unselected pills recede visually so the selected route's pill reads first.
            container.alpha = route.isSelected ? 1.0 : 0.6

            container.layer.shadowColor = UIColor.black.withAlphaComponent(route.isSelected ? 0.24 : 0.18).cgColor
            container.layer.shadowOffset = CGSize(width: 0, height: 2)
            container.layer.shadowRadius = route.isSelected ? 6 : 4
            container.layer.shadowOpacity = 1

            container.layer.borderColor = (route.isSelected
                ? UIColor.white.withAlphaComponent(0.58)
                : UIColor.white.withAlphaComponent(0.72)).cgColor
            container.layer.borderWidth = route.isSelected ? 1.2 : 1

            let durationLabel = UILabel(frame: CGRect(x: hPad, y: 4, width: pillW - hPad * 2, height: 14))
            durationLabel.text = durationText
            durationLabel.font = durationFont
            durationLabel.textColor = foregroundColor
            durationLabel.textAlignment = .center
            durationLabel.adjustsFontSizeToFitWidth = true
            durationLabel.minimumScaleFactor = 0.8
            container.addSubview(durationLabel)

            let detailLabel = UILabel(frame: CGRect(x: hPad, y: route.isSelected ? 19 : 17, width: pillW - hPad * 2, height: 13))
            detailLabel.text = detailText
            detailLabel.font = detailFont
            detailLabel.textColor = foregroundColor.withAlphaComponent(0.88)
            detailLabel.textAlignment = .center
            detailLabel.lineBreakMode = .byTruncatingTail
            detailLabel.adjustsFontSizeToFitWidth = true
            detailLabel.minimumScaleFactor = 0.72
            container.addSubview(detailLabel)

            return container
        }

        private func routeMapLabel(for route: RoutePolyline, travelMode: TravelMode, isMostShaded: Bool) -> String {
            switch travelMode {
            case .walking:
                if isMostShaded { return "Shade Route" }
                switch route.routeType {
                case .fastest: return "Direct Walk"
                case .greenest: return route.shadeScore >= 35 ? "Tree Canopy" : "Green Walk"
                case .shadiest: return route.shadeScore >= 35 ? "Tree Canopy" : "Green Walk"
                }
            case .bicycling:
                switch route.routeType {
                case .fastest: return "Direct Ride"
                case .greenest: return "Greenway"
                case .shadiest: return "Calm Streets"
                }
            case .transit:
                switch route.routeType {
                case .fastest: return "Fastest"
                case .greenest: return "Fewest Transfers"
                case .shadiest: return "Direct"
                }
            }
        }

        func fitBounds(on mapView: GMSMapView, req: FitBoundsRequest) {
            guard !req.coordinates.isEmpty else { return }
            var bounds: GMSCoordinateBounds? = nil
            for coord in req.coordinates {
                bounds = bounds?.includingCoordinate(coord)
                    ?? GMSCoordinateBounds(coordinate: coord, coordinate: coord)
            }
            if let b = bounds {
                mapView.animate(with: GMSCameraUpdate.fit(b, withPadding: req.paddingPts))
            }
        }

        // MARK: Marker management

        /// Most recent marker set + the zoom they were rendered at, so pins can be
        /// rescaled on zoom changes without the SwiftUI layer re-pushing markers.
        var lastMarkers: [BrightMarker] = []
        var lastPinZoom: Float = 0
        // The artwork is intentionally asymmetric inside its square canvas.
        // Anchor the actual lightning-bolt tip, not the image bounds.
        private let brightMapsPinTipAnchor = CGPoint(x: 0.16, y: 0.96)

        /// Maps the current map zoom to a pin scale factor. Zoomed out → small pin,
        /// zoomed in → near full size. Keeps the pin from dominating the map.
        private func pinScale(forZoom zoom: Float) -> CGFloat {
            let z = CGFloat(max(11, min(18, zoom)))
            let t = (z - 11) / (18 - 11)        // 0 (far) ... 1 (close)
            return 0.5 + t * 0.45               // 0.50 ... 0.95
        }

        func updateMarkers(on mapView: GMSMapView, markers: [BrightMarker]) {
            lastMarkers = markers
            lastPinZoom = mapView.camera.zoom
            let scale = pinScale(forZoom: mapView.camera.zoom)
            let newIDs = Set(markers.map { $0.id })
            // Remove stale
            for (id, gmsMarker) in gmsMarkerCache where !newIDs.contains(id) {
                gmsMarker.map = nil
                gmsMarkerCache.removeValue(forKey: id)
            }
            // Add / update
            for marker in markers {
                if let existing = gmsMarkerCache[marker.id] {
                    existing.position = marker.coordinate
                    existing.title = marker.title
                    applyIcon(to: existing, marker: marker, scale: scale)
                } else {
                    let gms = GMSMarker(position: marker.coordinate)
                    gms.title = marker.title
                    applyIcon(to: gms, marker: marker, scale: scale)
                    gms.userData = marker.id
                    gms.map = mapView
                    gmsMarkerCache[marker.id] = gms
                }
            }
        }

        /// Re-render cached pin icons at the current zoom's scale. Cheap no-op until
        /// the zoom moves enough to matter. Called from `idleAt`.
        func rescalePins(on mapView: GMSMapView) {
            let zoom = mapView.camera.zoom
            guard abs(zoom - lastPinZoom) >= 0.5, !lastMarkers.isEmpty else { return }
            lastPinZoom = zoom
            let scale = pinScale(forZoom: zoom)
            for marker in lastMarkers {
                guard let gms = gmsMarkerCache[marker.id] else { continue }
                applyIcon(to: gms, marker: marker, scale: scale)
            }
        }

        private func applyIcon(to gms: GMSMarker, marker: BrightMarker, scale: CGFloat) {
            if marker.showsTitle {
                gms.icon = nil
                gms.iconView = labeledPlaceMarker(title: marker.title, tint: UIColor(marker.color), scale: scale)
                gms.groundAnchor = labeledPlaceMarkerAnchor(title: marker.title, scale: scale)
            } else {
                gms.iconView = nil
                gms.icon = teardropIcon(color: UIColor(marker.color), scale: scale)
                gms.groundAnchor = brightMapsPinTipAnchor
            }
        }

        private func labeledPlaceMarkerAnchor(title: String, scale: CGFloat) -> CGPoint {
            let label = UILabel()
            label.text = title
            label.font = .systemFont(ofSize: 12, weight: .bold)
            label.numberOfLines = 1
            let maxLabelWidth: CGFloat = 150
            let textSize = label.sizeThatFits(CGSize(width: maxLabelWidth, height: 18))
            let pillWidth = min(maxLabelWidth, max(62, textSize.width + 22))
            let width = max(42, pillWidth)
            let pinSize: CGFloat = 60 * scale
            let pinTop: CGFloat = 16
            let height: CGFloat = max(54, pinTop + pinSize)
            let pinX = (width - pinSize) / 2
            return CGPoint(
                x: (pinX + pinSize * brightMapsPinTipAnchor.x) / width,
                y: (pinTop + pinSize * brightMapsPinTipAnchor.y) / height
            )
        }

        private func labeledPlaceMarker(title: String, tint: UIColor, scale: CGFloat = 1.0) -> UIView {
            let brandGreen = UIColor(hex: "#1B4332")
            let label = UILabel()
            label.text = title
            label.font = .systemFont(ofSize: 12, weight: .bold)
            label.textColor = .white
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            let maxLabelWidth: CGFloat = 150
            let textSize = label.sizeThatFits(CGSize(width: maxLabelWidth, height: 18))
            let pillWidth = min(maxLabelWidth, max(62, textSize.width + 22))
            let width = max(42, pillWidth)
            let pinSize: CGFloat = 60 * scale
            let pinTop: CGFloat = 16
            let height: CGFloat = max(54, pinTop + pinSize)
            let container = UIView(frame: CGRect(x: 0, y: 0, width: width, height: height))
            container.backgroundColor = .clear

            let pinImageView = UIImageView(image: UIImage(named: "BrightMapsPin") ?? teardropIcon(color: tint))
            pinImageView.contentMode = .scaleAspectFit
            pinImageView.frame = CGRect(x: (width - pinSize) / 2, y: pinTop, width: pinSize, height: pinSize)
            pinImageView.layer.shadowColor = UIColor.black.withAlphaComponent(0.28).cgColor
            pinImageView.layer.shadowRadius = 7
            pinImageView.layer.shadowOffset = CGSize(width: 0, height: 3)
            pinImageView.layer.shadowOpacity = 1
            container.addSubview(pinImageView)

            let pill = UIView(frame: CGRect(x: (width - pillWidth) / 2, y: 0, width: pillWidth, height: 28))
            pill.backgroundColor = brandGreen.withAlphaComponent(0.96)
            pill.layer.cornerRadius = 14
            pill.layer.borderColor = UIColor.white.withAlphaComponent(0.84).cgColor
            pill.layer.borderWidth = 1
            pill.layer.shadowColor = UIColor.black.withAlphaComponent(0.22).cgColor
            pill.layer.shadowRadius = 8
            pill.layer.shadowOffset = CGSize(width: 0, height: 3)
            pill.layer.shadowOpacity = 1
            container.addSubview(pill)

            label.frame = CGRect(x: 11, y: 5, width: pillWidth - 22, height: 18)
            pill.addSubview(label)

            return container
        }

        private func teardropIcon(color: UIColor, scale: CGFloat = 1.0) -> UIImage {
            if let image = UIImage(named: "BrightMapsPin") {
                // Base reduced from 76x92; multiplied by the zoom-derived scale.
                let targetSize = CGSize(width: 60 * scale, height: 73 * scale)
                let renderer = UIGraphicsImageRenderer(size: targetSize)
                return renderer.image { _ in
                    image.draw(in: CGRect(origin: .zero, size: targetSize))
                }
            }
            let size = CGSize(width: 36, height: 44)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let cgCtx = ctx.cgContext
                let cx = size.width / 2
                let r: CGFloat = 16
                let pinPath = UIBezierPath()
                // Circle top portion
                pinPath.addArc(withCenter: CGPoint(x: cx, y: r), radius: r,
                               startAngle: .pi, endAngle: 0, clockwise: true)
                // Teardrop point
                pinPath.addQuadCurve(to: CGPoint(x: cx, y: size.height - 4),
                                     controlPoint: CGPoint(x: cx + r, y: r * 2.4))
                pinPath.addQuadCurve(to: CGPoint(x: cx - r, y: r),
                                     controlPoint: CGPoint(x: cx - r, y: r * 2.4))
                pinPath.close()
                color.setFill()
                pinPath.fill()
                // Leaf icon in center
                UIColor.white.setStroke()
                let leafPath = UIBezierPath()
                leafPath.move(to: CGPoint(x: cx, y: r - 6))
                leafPath.addCurve(to: CGPoint(x: cx, y: r + 6),
                                  controlPoint1: CGPoint(x: cx + 7, y: r - 2),
                                  controlPoint2: CGPoint(x: cx + 7, y: r + 2))
                leafPath.addCurve(to: CGPoint(x: cx, y: r - 6),
                                  controlPoint1: CGPoint(x: cx - 7, y: r + 2),
                                  controlPoint2: CGPoint(x: cx - 7, y: r - 2))
                leafPath.lineWidth = 1.5
                cgCtx.setShadow(offset: .zero, blur: 0)
                leafPath.stroke()
            }
        }

        // MARK: Layer draw methods
        func mapLayerSignature(_ data: [String: MapLayerData], selectedFeatureID: String?) -> String {
            let layerSignature = data.keys.sorted().compactMap { key in
                guard let layer = data[key] else { return nil }
                return "\(key):\(layer.nonce.uuidString):\(layer.features.count)"
            }
            .joined(separator: "|")
            return "\(layerSignature)#selected:\(selectedFeatureID ?? "none")"
        }

        func drawMapLayers(on mapView: GMSMapView, data: [String: MapLayerData]) {
            mapLayerOverlays.forEach { $0.map = nil }
            mapLayerOverlays = []

            let layers = data.values.sorted { layerZIndex($0.layerType) < layerZIndex($1.layerType) }
            for layer in layers {
                if shouldRasterizeMapLayer(layer.layerType) {
                    drawRasterizedMapLayer(on: mapView, layerData: layer)
                    if let selected = layer.features.first(where: { $0.id == parent.selectedMapLayerFeatureID }) {
                        drawMapLayerFeature(on: mapView, layer: layer.layerType, feature: selected)
                    }
                    continue
                }

                let featureLimit = layer.layerType == .shade ? 2500 : 3500
                for feature in layer.features.prefix(featureLimit) {
                    drawMapLayerFeature(on: mapView, layer: layer.layerType, feature: feature)
                }
            }
        }

        private func shouldRasterizeMapLayer(_ layer: MapLayerType) -> Bool {
            switch layer {
            case .shade, .comfort, .heatIsland, .trails, .noise, .surface:
                return true
            case .aqi, .pollen, .restStops, .safety, .bike, .transit, .traffic, .satellite, .terrain, .amenities:
                return false
            }
        }

        private func drawRasterizedMapLayer(on mapView: GMSMapView, layerData: MapLayerData) {
            let featureLimit = rasterFeatureLimit(for: layerData.layerType)
            let features = Array(layerData.features.prefix(featureLimit))
            let coordinates = features.flatMap { mapLayerFeatureCoordinates($0) }
            guard coordinates.count >= 2,
                  let bounds = mapLayerBounds(for: coordinates) else { return }

            let image = renderMapLayerRasterImage(
                layer: layerData.layerType,
                features: features,
                bounds: bounds,
                size: CGSize(width: 720, height: 720)
            )
            let overlayBounds = GMSCoordinateBounds(
                coordinate: CLLocationCoordinate2D(latitude: bounds.south, longitude: bounds.west),
                coordinate: CLLocationCoordinate2D(latitude: bounds.north, longitude: bounds.east)
            )
            let overlay = GMSGroundOverlay(bounds: overlayBounds, icon: image)
            overlay.zIndex = layerZIndex(layerData.layerType)
            overlay.opacity = Float(rasterOpacity(for: layerData.layerType))
            overlay.map = mapView
            mapLayerOverlays.append(overlay)

            for feature in features where feature.properties["locked"] == "true" {
                guard let midpoint = middleCoordinate(of: mapLayerFeatureCoordinates(feature)) else { continue }
                let marker = GMSMarker(position: midpoint)
                marker.iconView = lockedLayerMarkerView()
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.zIndex = layerZIndex(layerData.layerType) + 4
                marker.map = mapView
                mapLayerOverlays.append(marker)
            }
        }

        private func renderMapLayerRasterImage(
            layer: MapLayerType,
            features: [MapLayerFeature],
            bounds: MapBounds,
            size: CGSize
        ) -> UIImage {
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { context in
                let cg = context.cgContext
                cg.setAllowsAntialiasing(true)
                cg.setShouldAntialias(true)
                cg.interpolationQuality = .high
                cg.setLineJoin(.round)
                cg.setLineCap(.round)

                for feature in features {
                    let color = layerHeatUIColor(layer, feature: feature)
                    let selected = feature.id == parent.selectedMapLayerFeatureID
                    let locked = feature.properties["locked"] == "true"
                    let baseAlpha = rasterFeatureAlpha(for: layer, selected: selected, locked: locked)
                    let strokeWidth = rasterLineWidth(for: layer, selected: selected)

                    for line in mapLayerLineGroups(feature) where line.count >= 2 {
                        let path = UIBezierPath()
                        path.lineJoinStyle = .round
                        path.lineCapStyle = .round
                        for (index, coordinate) in line.enumerated() {
                            let point = rasterPoint(for: coordinate, bounds: bounds, size: size)
                            if index == 0 {
                                path.move(to: point)
                            } else {
                                path.addLine(to: point)
                            }
                        }

                        color.withAlphaComponent(baseAlpha * 0.24).setStroke()
                        path.lineWidth = strokeWidth + 8
                        path.stroke()

                        color.withAlphaComponent(baseAlpha).setStroke()
                        path.lineWidth = strokeWidth
                        path.stroke()
                    }

                    for rings in mapLayerPolygonGroups(feature) {
                        guard let outer = rings.first, outer.count >= 3 else { continue }
                        let path = UIBezierPath()
                        for (index, coordinate) in outer.enumerated() {
                            let point = rasterPoint(for: coordinate, bounds: bounds, size: size)
                            if index == 0 {
                                path.move(to: point)
                            } else {
                                path.addLine(to: point)
                            }
                        }
                        path.close()
                        color.withAlphaComponent(baseAlpha * 0.34).setFill()
                        path.fill()
                        color.withAlphaComponent(baseAlpha * 0.68).setStroke()
                        path.lineWidth = max(1.4, strokeWidth * 0.55)
                        path.stroke()
                    }
                }
            }
        }

        private func mapLayerFeatureCoordinates(_ feature: MapLayerFeature) -> [CLLocationCoordinate2D] {
            switch feature.geometry {
            case .point(let coordinate):
                return [coordinate]
            case .lineString(let coordinates):
                return coordinates
            case .multiLineString(let lines):
                return lines.flatMap { $0 }
            case .polygon(let rings):
                return rings.flatMap { $0 }
            case .multiPolygon(let polygons):
                return polygons.flatMap { $0.flatMap { $0 } }
            }
        }

        private func mapLayerLineGroups(_ feature: MapLayerFeature) -> [[CLLocationCoordinate2D]] {
            switch feature.geometry {
            case .lineString(let coordinates):
                return [coordinates]
            case .multiLineString(let lines):
                return lines
            case .polygon(let rings):
                return rings
            case .multiPolygon(let polygons):
                return polygons.flatMap { $0 }
            case .point:
                return []
            }
        }

        private func mapLayerPolygonGroups(_ feature: MapLayerFeature) -> [[[CLLocationCoordinate2D]]] {
            switch feature.geometry {
            case .polygon(let rings):
                return [rings]
            case .multiPolygon(let polygons):
                return polygons
            case .point, .lineString, .multiLineString:
                return []
            }
        }

        private func mapLayerBounds(for coordinates: [CLLocationCoordinate2D]) -> MapBounds? {
            let valid = coordinates.filter {
                (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
            }
            guard !valid.isEmpty else { return nil }
            let lats = valid.map(\.latitude)
            let lngs = valid.map(\.longitude)
            let south = lats.min() ?? 0
            let north = lats.max() ?? 0
            let west = lngs.min() ?? 0
            let east = lngs.max() ?? 0
            let latPad = max((north - south) * 0.08, 0.0008)
            let lngPad = max((east - west) * 0.08, 0.0008)
            return MapBounds(
                south: south - latPad,
                west: west - lngPad,
                north: north + latPad,
                east: east + lngPad
            )
        }

        private func rasterPoint(for coordinate: CLLocationCoordinate2D, bounds: MapBounds, size: CGSize) -> CGPoint {
            let lngSpan = max(bounds.east - bounds.west, 0.000001)
            let latSpan = max(bounds.north - bounds.south, 0.000001)
            let x = CGFloat((coordinate.longitude - bounds.west) / lngSpan) * size.width
            let y = CGFloat((bounds.north - coordinate.latitude) / latSpan) * size.height
            return CGPoint(x: x, y: y)
        }

        private func middleCoordinate(of coordinates: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D? {
            guard !coordinates.isEmpty else { return nil }
            return coordinates[coordinates.count / 2]
        }

        private func rasterFeatureLimit(for layer: MapLayerType) -> Int {
            switch layer {
            case .shade: return 3000
            case .comfort, .trails: return 1200
            case .heatIsland, .noise, .surface: return 1800
            default: return 1000
            }
        }

        private func rasterOpacity(for layer: MapLayerType) -> CGFloat {
            switch layer {
            case .comfort: return 0.82
            case .trails: return 0.86
            case .shade: return 0.72
            case .heatIsland: return 0.66
            case .noise, .surface: return 0.62
            default: return 0.70
            }
        }

        private func rasterFeatureAlpha(for layer: MapLayerType, selected: Bool, locked: Bool) -> CGFloat {
            if locked { return 0.18 }
            if selected { return 0.98 }
            switch layer {
            case .comfort, .trails: return 0.70
            case .shade: return 0.58
            case .heatIsland: return 0.54
            default: return 0.50
            }
        }

        private func rasterLineWidth(for layer: MapLayerType, selected: Bool) -> CGFloat {
            let base: CGFloat
            switch layer {
            case .trails: base = 5.4
            case .comfort: base = 5.0
            case .shade: base = 4.4
            default: base = 4.0
            }
            return selected ? base + 2.5 : base
        }

        private func layerHeatUIColor(_ layer: MapLayerType, feature: MapLayerFeature) -> UIColor {
            if let hex = feature.colorHex, !hex.isEmpty {
                return UIColor(hex: hex)
            }

            switch layer {
            case .shade, .comfort, .trails:
                let value = doubleMapLayerProperty(feature, keys: [
                    "shade_pct",
                    "shade_percent",
                    "avg_shade_percent",
                    "avg_canopy_pct",
                    "comfort_score"
                ]) ?? 50
                switch value {
                case 70...:
                    return UIColor(hex: "#1A6E3A")
                case 40..<70:
                    return UIColor(hex: "#5EBF8A")
                default:
                    return UIColor(hex: "#D9A441")
                }
            case .heatIsland:
                return UIColor(hex: "#E67E22")
            case .noise:
                return UIColor(hex: "#D4A843")
            case .surface:
                return UIColor(hex: "#5F5E5A")
            default:
                return layerUIColor(layer, feature: feature)
            }
        }

        private func doubleMapLayerProperty(_ feature: MapLayerFeature, keys: [String]) -> Double? {
            for key in keys {
                guard let raw = feature.properties[key], let value = Double(raw) else { continue }
                return value <= 1 && key.contains("score") ? value * 100 : value
            }
            return nil
        }

        private func drawMapLayerFeature(on mapView: GMSMapView, layer: MapLayerType, feature: MapLayerFeature) {
            switch feature.geometry {
            case .point(let coordinate):
                drawMapLayerPoint(on: mapView, layer: layer, coordinate: coordinate, feature: feature)
            case .lineString(let coords):
                drawMapLayerLine(on: mapView, layer: layer, coords: coords, feature: feature)
            case .multiLineString(let lines):
                for coords in lines {
                    drawMapLayerLine(on: mapView, layer: layer, coords: coords, feature: feature)
                }
            case .polygon(let rings):
                drawMapLayerPolygon(on: mapView, layer: layer, rings: rings, feature: feature)
            case .multiPolygon(let polygons):
                for rings in polygons {
                    drawMapLayerPolygon(on: mapView, layer: layer, rings: rings, feature: feature)
                }
            }
        }

        private func drawMapLayerLine(on mapView: GMSMapView, layer: MapLayerType, coords: [CLLocationCoordinate2D], feature: MapLayerFeature) {
            guard coords.count >= 2 else { return }
            let path = GMSMutablePath()
            coords.forEach { path.add($0) }

            let line = GMSPolyline(path: path)
            let isSelected = feature.id == parent.selectedMapLayerFeatureID
            let isLocked = feature.properties["locked"] == "true"
            line.strokeColor = layerUIColor(layer, feature: feature).withAlphaComponent(lineAlpha(for: layer, selected: isSelected, locked: isLocked))
            line.strokeWidth = lineWidth(for: layer, selected: isSelected, locked: isLocked)
            line.geodesic = true
            line.zIndex = layerZIndex(layer) + (isSelected ? 8 : 0)
            line.map = mapView
            mapLayerOverlays.append(line)

            if isLocked {
                let midpoint = coords[coords.count / 2]
                let marker = GMSMarker(position: midpoint)
                marker.iconView = lockedLayerMarkerView()
                marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                marker.zIndex = layerZIndex(layer) + 4
                marker.map = mapView
                mapLayerOverlays.append(marker)
            }
        }

        private func drawMapLayerPolygon(on mapView: GMSMapView, layer: MapLayerType, rings: [[CLLocationCoordinate2D]], feature: MapLayerFeature) {
            guard let outer = rings.first, outer.count >= 3 else { return }
            let path = GMSMutablePath()
            outer.forEach { path.add($0) }

            let polygon = GMSPolygon(path: path)
            let color = layerUIColor(layer, feature: feature)
            polygon.fillColor = color.withAlphaComponent(polygonAlpha(for: layer))
            polygon.strokeColor = color.withAlphaComponent(0.55)
            polygon.strokeWidth = 1
            polygon.zIndex = layerZIndex(layer)
            polygon.map = mapView
            mapLayerOverlays.append(polygon)
        }

        private func drawMapLayerPoint(on mapView: GMSMapView, layer: MapLayerType, coordinate: CLLocationCoordinate2D, feature: MapLayerFeature) {
            let color = layerUIColor(layer, feature: feature)
            let radius: CLLocationDistance
            switch layer {
            case .aqi, .pollen:
                radius = 1300
            case .shade:
                radius = 12
            case .restStops:
                radius = 0
            default:
                radius = 45
            }

            if radius > 0 {
                let circle = GMSCircle(position: coordinate, radius: radius)
                circle.fillColor = color.withAlphaComponent(layer == .shade ? 0.22 : 0.16)
                circle.strokeColor = color.withAlphaComponent(layer == .shade ? 0.38 : 0.48)
                circle.strokeWidth = layer == .shade ? 0.5 : 1.2
                circle.zIndex = layerZIndex(layer)
                circle.map = mapView
                mapLayerOverlays.append(circle)
            }

            if layer == .aqi || layer == .pollen || layer == .restStops {
                let marker = GMSMarker(position: coordinate)
                marker.iconView = mapLayerMarkerView(layer: layer, feature: feature, color: color)
                marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
                marker.title = feature.properties["name"] ?? layer.displayName
                marker.zIndex = layerZIndex(layer) + 10
                marker.map = mapView
                mapLayerOverlays.append(marker)
            }
        }

        private func mapLayerMarkerView(layer: MapLayerType, feature: MapLayerFeature, color: UIColor) -> UIView {
            let labelText: String
            switch layer {
            case .aqi:
                labelText = "AQI \(feature.properties["aqi"] ?? "")".trimmingCharacters(in: .whitespaces)
            case .pollen:
                labelText = "Pollen \(feature.properties["index"] ?? feature.properties["upi"] ?? "")".trimmingCharacters(in: .whitespaces)
            case .restStops:
                labelText = feature.properties["name"] ?? feature.properties["amenity"] ?? "Rest"
            default:
                labelText = layer.displayName
            }

            let symbolName = layer.icon
            let label = UILabel()
            label.text = labelText.isEmpty ? layer.displayName : labelText
            label.font = .systemFont(ofSize: 12, weight: .bold)
            label.textColor = .white
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail

            let maxTextWidth: CGFloat = 120
            let textSize = label.sizeThatFits(CGSize(width: maxTextWidth, height: 18))
            let width = min(maxTextWidth + 44, max(42, textSize.width + 42))
            let height: CGFloat = layer == .restStops ? 32 : 34
            let container = UIView(frame: CGRect(x: 0, y: 0, width: width, height: height))
            container.backgroundColor = color.withAlphaComponent(0.94)
            container.layer.cornerRadius = height / 2
            container.layer.borderColor = UIColor.white.withAlphaComponent(0.82).cgColor
            container.layer.borderWidth = 1
            container.layer.shadowColor = UIColor.black.withAlphaComponent(0.20).cgColor
            container.layer.shadowRadius = 7
            container.layer.shadowOffset = CGSize(width: 0, height: 3)
            container.layer.shadowOpacity = 1

            let icon = UIImageView(image: UIImage(systemName: symbolName))
            icon.tintColor = .white
            icon.contentMode = .scaleAspectFit
            icon.frame = CGRect(x: 11, y: (height - 15) / 2, width: 15, height: 15)
            container.addSubview(icon)

            label.frame = CGRect(x: 31, y: (height - 18) / 2, width: width - 40, height: 18)
            container.addSubview(label)
            return container
        }

        private func layerUIColor(_ layer: MapLayerType, feature: MapLayerFeature) -> UIColor {
            if let hex = feature.colorHex, !hex.isEmpty {
                return UIColor(hex: hex)
            }
            switch layer {
            case .shade, .comfort, .trails:
                return UIColor(hex: "#1A6E3A")
            case .heatIsland:
                return UIColor(hex: "#E67E22")
            case .aqi:
                if let aqi = Int(feature.properties["aqi"] ?? "") {
                    return aqiColor(for: aqi)
                }
                return UIColor(hex: "#185FA5")
            case .pollen:
                return UIColor(hex: "#5A9E6A")
            case .noise:
                return UIColor(hex: "#D4A843")
            case .surface:
                return UIColor(hex: "#5F5E5A")
            case .restStops:
                return UIColor(hex: "#185FA5")
            case .safety, .bike, .transit, .traffic, .satellite, .terrain, .amenities:
                return UIColor(hex: "#5F5E5A")
            }
        }

        private func layerZIndex(_ layer: MapLayerType) -> Int32 {
            switch layer {
            case .shade: return 2
            case .comfort: return 5
            case .heatIsland: return 4
            case .aqi, .pollen: return 6
            case .trails: return 8
            case .noise, .surface: return 5
            case .restStops: return 18
            case .safety, .bike, .transit, .traffic, .satellite, .terrain, .amenities: return 3
            }
        }

        private func lineWidth(for layer: MapLayerType, selected: Bool = false, locked: Bool = false) -> CGFloat {
            if locked { return 2 }
            if selected { return layer == .trails ? 5 : 6 }
            switch layer {
            case .trails: return 5.5
            case .comfort: return 4.5
            case .noise, .surface, .heatIsland: return 4
            default: return 3
            }
        }

        private func lineAlpha(for layer: MapLayerType, selected: Bool = false, locked: Bool = false) -> CGFloat {
            if locked { return 0.2 }
            if selected { return 1.0 }
            switch layer {
            case .comfort, .trails: return 0.82
            case .noise, .surface, .heatIsland: return 0.72
            default: return 0.68
            }
        }

        private func lockedLayerMarkerView() -> UIView {
            let size: CGFloat = 28
            let container = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
            container.backgroundColor = UIColor(Color.surfaceDark.opacity(0.82))
            container.layer.cornerRadius = size / 2
            container.layer.borderColor = UIColor.white.withAlphaComponent(0.72).cgColor
            container.layer.borderWidth = 1

            let imageView = UIImageView(image: UIImage(systemName: "lock.fill"))
            imageView.tintColor = .white
            imageView.contentMode = .scaleAspectFit
            imageView.frame = CGRect(x: 7, y: 7, width: 14, height: 14)
            container.addSubview(imageView)
            return container
        }

        private func polygonAlpha(for layer: MapLayerType) -> CGFloat {
            switch layer {
            case .shade: return 0.24
            case .heatIsland: return 0.18
            default: return 0.14
            }
        }

        func drawComfortCanvas(on mapView: GMSMapView, data: ComfortCanvasData?) {
            comfortCanvasOverlay?.map = nil
            comfortCanvasOverlay = nil
            comfortCanvasTimer?.invalidate()
            comfortCanvasTimer = nil

            guard let data else { return }

            let image = renderComfortCanvasImage(data: data, size: CGSize(width: 220, height: 220))
            let position = CLLocationCoordinate2D(
                latitude: (data.bbox.north + data.bbox.south) / 2,
                longitude: (data.bbox.east + data.bbox.west) / 2
            )
            let bounds = GMSCoordinateBounds(
                coordinate: CLLocationCoordinate2D(latitude: data.bbox.south, longitude: data.bbox.west),
                coordinate: CLLocationCoordinate2D(latitude: data.bbox.north, longitude: data.bbox.east)
            )
            let overlay = GMSGroundOverlay(bounds: bounds, icon: image)
            overlay.position = position
            overlay.bearing = 0
            overlay.zIndex = 1
            overlay.opacity = Float(0.18 + data.daylightIntensity * 0.08)
            overlay.map = mapView
            comfortCanvasOverlay = overlay
        }

        private func renderComfortCanvasImage(data: ComfortCanvasData, size: CGSize) -> UIImage {
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { context in
                let cg = context.cgContext
                cg.setAllowsAntialiasing(true)
                cg.interpolationQuality = .high

                let cellWidth = size.width / CGFloat(max(1, data.resolution))
                let cellHeight = size.height / CGFloat(max(1, data.resolution))

                for cell in data.cells {
                    let x = CGFloat(cell.col) * cellWidth
                    let y = size.height - CGFloat(cell.row + 1) * cellHeight
                    let rect = CGRect(x: x, y: y, width: ceil(cellWidth) + 1, height: ceil(cellHeight) + 1)
                    let color: UIColor
                    let alpha: CGFloat
                    if cell.shade >= 0.5 {
                        color = UIColor(hex: "#1B4D3E")
                        alpha = CGFloat(0.16 + data.daylightIntensity * 0.14)
                    } else {
                        color = UIColor(hex: "#E6A04B")
                        alpha = CGFloat(0.10 + data.daylightIntensity * 0.10)
                    }
                    cg.setFillColor(color.withAlphaComponent(alpha).cgColor)
                    cg.fill(rect)
                }

                let gradientColors = [
                    UIColor(hex: "#1B4D3E").withAlphaComponent(0.16).cgColor,
                    UIColor.clear.cgColor,
                    UIColor(hex: "#E9A03B").withAlphaComponent(0.18).cgColor,
                ] as CFArray
                let locations: [CGFloat] = [0.0, 0.55, 1.0]
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradientColors, locations: locations) {
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: size.width * 0.25, y: 0),
                        end: CGPoint(x: size.width * 0.75, y: size.height),
                        options: []
                    )
                }
            }
        }

        func drawShadeLayer(on mapView: GMSMapView, data: ShadeLayerData?) {
            shadeOverlays.forEach { $0.map = nil }
            shadeOverlays = []
            guard let data = data else { return }
            for ring in data.polygons {
                guard ring.count >= 3 else { continue }
                let path = GMSMutablePath()
                for coord in ring where coord.count >= 2 {
                    path.add(CLLocationCoordinate2D(latitude: coord[1], longitude: coord[0]))
                }
                guard path.count() >= 3 else { continue }
                let poly = GMSPolygon(path: path)
                poly.fillColor = UIColor(red: 0.067, green: 0.667, blue: 0.694, alpha: 0.25)
                poly.strokeColor = UIColor(red: 0.067, green: 0.667, blue: 0.694, alpha: 0.6)
                poly.strokeWidth = 1
                poly.zIndex = 5
                poly.map = mapView
                shadeOverlays.append(poly)
            }
        }

        func drawCrimeLayer(on mapView: GMSMapView, data: CrimeLayerData?) {
            crimeOverlays.forEach { $0.map = nil }
            crimeOverlays = []
            guard let data = data else { return }
            for pt in data.points {
                let circle = GMSCircle(position: CLLocationCoordinate2D(latitude: pt.lat, longitude: pt.lng), radius: 80)
                switch pt.severity {
                case "high":   circle.fillColor = UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 0.35)
                               circle.strokeColor = UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 0.7)
                case "medium": circle.fillColor = UIColor(red: 0.96, green: 0.62, blue: 0.14, alpha: 0.3)
                               circle.strokeColor = UIColor(red: 0.96, green: 0.62, blue: 0.14, alpha: 0.65)
                default:       circle.fillColor = UIColor(red: 0.58, green: 0.64, blue: 0.71, alpha: 0.2)
                               circle.strokeColor = UIColor(red: 0.58, green: 0.64, blue: 0.71, alpha: 0.5)
                }
                circle.strokeWidth = 1
                circle.zIndex = 6
                circle.map = mapView
                crimeOverlays.append(circle)
            }
        }

        func drawBikeLayer(on mapView: GMSMapView, data: BikeLayerData?) {
            bikeOverlays.forEach { $0.map = nil }
            bikeOverlays = []
            guard let data = data else { return }
            for path in data.paths {
                guard path.coords.count >= 2 else { continue }
                let gmsPath = GMSMutablePath()
                for coordinate in path.coords where coordinate.count >= 2 {
                    gmsPath.add(CLLocationCoordinate2D(latitude: coordinate[1], longitude: coordinate[0]))
                }
                guard gmsPath.count() >= 2 else { continue }
                let line = GMSPolyline(path: gmsPath)
                switch path.type {
                case "protected_lane", "bike_trail", "bike_path", "track":
                    line.strokeColor = UIColor(red: 0.106, green: 0.263, blue: 0.196, alpha: 0.9)
                    line.strokeWidth = 4
                case "bike_lane", "lane":
                    line.strokeColor = UIColor(red: 0.33, green: 0.64, blue: 0.38, alpha: 0.85)
                    line.strokeWidth = 3
                default:
                    line.strokeColor = UIColor(red: 0.53, green: 0.77, blue: 0.56, alpha: 0.75)
                    line.strokeWidth = 2
                }
                line.geodesic = true
                line.zIndex = 4
                line.map = mapView
                bikeOverlays.append(line)
            }
        }

        func clearBikeLayer() {
            bikeOverlays.forEach { $0.map = nil }
            bikeOverlays = []
            lastBikeNonce = nil
        }

        func drawAQILayer(on mapView: GMSMapView, data: AQILayerData?) {
            aqiOverlays.forEach { $0.map = nil }
            aqiOverlays = []
            guard let sample = data?.samples.first else { return }

            let coordinate = CLLocationCoordinate2D(latitude: sample.lat, longitude: sample.lng)
            let color = aqiColor(for: sample.aqi)

            let circle = GMSCircle(position: coordinate, radius: 1450)
            circle.fillColor = color.withAlphaComponent(0.18)
            circle.strokeColor = color.withAlphaComponent(0.55)
            circle.strokeWidth = 1.5
            circle.zIndex = 3
            circle.map = mapView
            aqiOverlays.append(circle)

            let marker = GMSMarker(position: coordinate)
            marker.iconView = aqiPillView(sample: sample, color: color)
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.zIndex = 22
            marker.map = mapView
            aqiOverlays.append(marker)
        }

        func drawRestStopLayer(on mapView: GMSMapView, data: RestStopLayerData?) {
            restStopMarkers.forEach { $0.map = nil }
            restStopMarkers = []
            guard let data else { return }

            for stop in data.stops.prefix(30) {
                let marker = GMSMarker(position: stop.coordinate)
                marker.iconView = restStopMarkerView(stop)
                marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
                marker.title = stop.name
                marker.userData = "reststop:\(stop.id)"
                marker.zIndex = 24
                marker.map = mapView
                restStopMarkers.append(marker)
            }
        }

        func clearRestStopLayer() {
            restStopMarkers.forEach { $0.map = nil }
            restStopMarkers = []
            lastRestStopNonce = nil
        }

        private func aqiColor(for aqi: Int) -> UIColor {
            switch aqi {
            case ...50: return UIColor(hex: "#2E7D5E")
            case 51...100: return UIColor(hex: "#F4B740")
            case 101...150: return UIColor(hex: "#E76F51")
            case 151...200: return UIColor(hex: "#D64545")
            case 201...300: return UIColor(hex: "#7C3AED")
            default: return UIColor(hex: "#7F1D1D")
            }
        }

        private func aqiPillView(sample: AQILayerData.Sample, color: UIColor) -> UIView {
            let label = UILabel()
            label.text = "AQI \(sample.aqi) · \(sample.label)"
            label.font = .systemFont(ofSize: 13, weight: .bold)
            label.textColor = .white
            label.numberOfLines = 1
            label.sizeToFit()

            let width = max(106, label.frame.width + 28)
            let container = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 34))
            container.backgroundColor = color.withAlphaComponent(0.94)
            container.layer.cornerRadius = 17
            container.layer.borderColor = UIColor.white.withAlphaComponent(0.82).cgColor
            container.layer.borderWidth = 1
            container.layer.shadowColor = UIColor.black.withAlphaComponent(0.22).cgColor
            container.layer.shadowRadius = 8
            container.layer.shadowOffset = CGSize(width: 0, height: 3)
            container.layer.shadowOpacity = 1

            label.frame = CGRect(x: 14, y: 8, width: width - 28, height: 18)
            container.addSubview(label)
            return container
        }

        private func restStopMarkerView(_ stop: RestStop) -> UIView {
            let tint = UIColor(hex: "#0F6E56")
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 42))
            container.backgroundColor = .clear

            let circle = UIView(frame: CGRect(x: 3, y: 0, width: 28, height: 28))
            circle.backgroundColor = .white
            circle.layer.cornerRadius = 14
            circle.layer.borderColor = tint.cgColor
            circle.layer.borderWidth = 2
            circle.layer.shadowColor = UIColor.black.withAlphaComponent(0.22).cgColor
            circle.layer.shadowRadius = 6
            circle.layer.shadowOffset = CGSize(width: 0, height: 3)
            circle.layer.shadowOpacity = 1
            container.addSubview(circle)

            let symbol = UIImageView(image: UIImage(systemName: "toilet"))
            symbol.tintColor = tint
            symbol.contentMode = .scaleAspectFit
            symbol.frame = circle.bounds.insetBy(dx: 7, dy: 7)
            circle.addSubview(symbol)

            let pointer = UIView(frame: CGRect(x: 14, y: 24, width: 8, height: 8))
            pointer.backgroundColor = .white
            pointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
            pointer.layer.borderColor = tint.cgColor
            pointer.layer.borderWidth = 1
            container.addSubview(pointer)

            return container
        }

        // MARK: - Amenities Layer (Pro-gated bike parking, benches, water, etc.)

        func drawAmenitiesLayer(on mapView: GMSMapView, data: RestStopLayerData?) {
            amenitiesMarkers.forEach { $0.map = nil }
            amenitiesMarkers = []
            guard let data else { return }

            for stop in data.stops.prefix(40) {
                let marker = GMSMarker(position: stop.coordinate)
                marker.iconView = amenitiesMarkerView(stop)
                marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
                marker.title = stop.name
                marker.userData = "amenity:\(stop.id)"
                marker.zIndex = 24
                marker.map = mapView
                amenitiesMarkers.append(marker)
            }
        }

        func clearAmenitiesLayer() {
            amenitiesMarkers.forEach { $0.map = nil }
            amenitiesMarkers = []
            lastAmenitiesNonce = nil
        }

        private func amenitiesMarkerView(_ stop: RestStop) -> UIView {
            let tint = UIColor(stop.kind.color)
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 42))
            container.backgroundColor = .clear

            let circle = UIView(frame: CGRect(x: 3, y: 0, width: 28, height: 28))
            circle.backgroundColor = .white
            circle.layer.cornerRadius = 14
            circle.layer.borderColor = tint.cgColor
            circle.layer.borderWidth = 2
            circle.layer.shadowColor = UIColor.black.withAlphaComponent(0.22).cgColor
            circle.layer.shadowRadius = 6
            circle.layer.shadowOffset = CGSize(width: 0, height: 3)
            circle.layer.shadowOpacity = 1
            container.addSubview(circle)

            let symbol = UIImageView(image: UIImage(systemName: stop.kind.icon))
            symbol.tintColor = tint
            symbol.contentMode = .scaleAspectFit
            symbol.frame = circle.bounds.insetBy(dx: 7, dy: 7)
            circle.addSubview(symbol)

            let pointer = UIView(frame: CGRect(x: 14, y: 24, width: 8, height: 8))
            pointer.backgroundColor = .white
            pointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
            pointer.layer.borderColor = tint.cgColor
            pointer.layer.borderWidth = 1
            container.addSubview(pointer)

            return container
        }

        // MARK: - Score-Colored Route Drawing
        
        /// Draw route segments with colors based on segment scores.
        /// Used when useScoreColoring is true and segmentScores are provided.
        func drawScoreColoredRoute(
            on mapView: GMSMapView,
            coordinates: [CLLocationCoordinate2D],
            scores: [SegmentScore],
            colorScheme: RouteColorScheme
        ) {
            // Clear existing score-colored polylines
            scoreColoredPolylines.forEach { $0.map = nil }
            scoreColoredPolylines = []
            
            guard !coordinates.isEmpty, !scores.isEmpty else { return }
            
            let coordCount = coordinates.count
            let scoreCount = scores.count
            
            // Each score segment spans multiple coordinates
            let coordsPerSegment = max(1, (coordCount - 1) / scoreCount)
            
            // Draw white casing first
            let fullPath = GMSMutablePath()
            coordinates.forEach { fullPath.add($0) }
            
            let casing = GMSPolyline(path: fullPath)
            casing.strokeWidth = selectedRouteCasingWidth
            casing.strokeColor = .white
            configureStreetPolyline(casing)
            casing.zIndex = 9
            casing.map = mapView
            scoreColoredPolylines.append(casing)
            
            // Draw each segment with its score color
            for (idx, score) in scores.enumerated() {
                let startIdx = idx * coordsPerSegment
                let endIdx = min(startIdx + coordsPerSegment + 1, coordCount)
                
                guard startIdx < coordCount, endIdx > startIdx else { continue }
                
                let segCoords = Array(coordinates[startIdx..<endIdx])
                guard segCoords.count >= 2 else { continue }
                
                let segPath = GMSMutablePath()
                segCoords.forEach { segPath.add($0) }
                
                let segLine = GMSPolyline(path: segPath)
                segLine.strokeWidth = selectedRouteStrokeWidth
                segLine.strokeColor = colorForScore(score, scheme: colorScheme)
                configureStreetPolyline(segLine)
                segLine.zIndex = 10
                segLine.map = mapView
                scoreColoredPolylines.append(segLine)
            }
            
            // Handle remaining coordinates
            let coveredCoords = min(scores.count * coordsPerSegment + 1, coordCount)
            if coveredCoords < coordCount, let lastScore = scores.last {
                let remaining = Array(coordinates[coveredCoords - 1..<coordCount])
                if remaining.count >= 2 {
                    let remPath = GMSMutablePath()
                    remaining.forEach { remPath.add($0) }
                    
                    let remLine = GMSPolyline(path: remPath)
                    remLine.strokeWidth = selectedRouteStrokeWidth
                    remLine.strokeColor = colorForScore(lastScore, scheme: colorScheme)
                    configureStreetPolyline(remLine)
                    remLine.zIndex = 10
                    remLine.map = mapView
                    scoreColoredPolylines.append(remLine)
                }
            }
            
            lastScoreColorScheme = colorScheme
            lastSegmentScoresCount = scores.count
        }
        
        /// Clear score-colored polylines.
        func clearScoreColoredRoute() {
            scoreColoredPolylines.forEach { $0.map = nil }
            scoreColoredPolylines = []
            lastSegmentScoresCount = 0
        }
        
        /// Get color for a segment score based on the selected color scheme.
        private func colorForScore(_ score: SegmentScore, scheme: RouteColorScheme) -> UIColor {
            switch scheme {
            case .comfort: return score.primaryColor
            case .shade:   return score.shadeColor
            case .safety:  return score.safetyColor
            case .noise:   return score.noiseColor
            }
        }

        // MARK: GMSMapViewDelegate
        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            // Manual fallback for route taps when the overlay delegate does not fire.
            let selectedId = parent.routePolylines.first(where: { $0.isSelected })?.id
            var bestRoute: RoutePolyline? = nil
            let tapPoint = mapView.projection.point(for: coordinate)
            let edgeCoordinate = mapView.projection.coordinate(for: CGPoint(x: tapPoint.x + 20, y: tapPoint.y))
            let tapRadiusMeters = max(12, min(60, haversineMeters(coordinate, edgeCoordinate)))
            var bestDist = tapRadiusMeters

            for route in parent.routePolylines where route.id != selectedId {
                guard let bounds = routeBoundsMap[route.id],
                      bounds.contains(coordinate, marginMeters: tapRadiusMeters),
                      let coords = simplifiedRouteCoords[route.id],
                      coords.count >= 2 else { continue }

                for index in 0..<(coords.count - 1) {
                    let dist = distanceMeters(
                        from: coordinate,
                        toSegmentStart: coords[index],
                        end: coords[index + 1]
                    )
                    if dist < bestDist {
                        bestDist = dist
                        bestRoute = route
                    }
                }
            }
            if let r = bestRoute {
                DispatchQueue.main.async { self.parent.onPolylineTap?(r.id) }
            } else {
                parent.onMapTap?(coordinate)
            }
        }

        func mapView(_ mapView: GMSMapView, didLongPressAt coordinate: CLLocationCoordinate2D) {
            DispatchQueue.main.async { self.parent.onMapLongPress?(coordinate) }
        }

        /// Fired when the user taps any tappable GMSOverlay (polyline, polygon, circle).
        func mapView(_ mapView: GMSMapView, didTap overlay: GMSOverlay) {
            if let polyline = overlay as? GMSPolyline,
               let routeId = polylineToRouteId[polyline] {
                DispatchQueue.main.async { self.parent.onPolylineTap?(routeId) }
            }
        }

        private func haversineMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            let R = 6_371_000.0
            let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
            let dLat = (b.latitude - a.latitude) * .pi / 180
            let dLon = (b.longitude - a.longitude) * .pi / 180
            let x = sin(dLat/2)*sin(dLat/2) + cos(lat1)*cos(lat2)*sin(dLon/2)*sin(dLon/2)
            return R * 2 * atan2(sqrt(x), sqrt(1-x))
        }

        private func bounds(for coords: [CLLocationCoordinate2D]) -> MapBounds {
            let lats = coords.map(\.latitude)
            let lngs = coords.map(\.longitude)
            return MapBounds(
                south: lats.min() ?? 0,
                west: lngs.min() ?? 0,
                north: lats.max() ?? 0,
                east: lngs.max() ?? 0
            )
        }

        private func simplifyRoute(_ coords: [CLLocationCoordinate2D], toleranceMeters: Double) -> [CLLocationCoordinate2D] {
            guard coords.count > 2 else { return coords }
            var keep = Array(repeating: false, count: coords.count)
            keep[0] = true
            keep[coords.count - 1] = true
            simplifyRouteRange(coords, start: 0, end: coords.count - 1, toleranceMeters: toleranceMeters, keep: &keep)
            return coords.indices.compactMap { keep[$0] ? coords[$0] : nil }
        }

        private func simplifyRouteRange(
            _ coords: [CLLocationCoordinate2D],
            start: Int,
            end: Int,
            toleranceMeters: Double,
            keep: inout [Bool]
        ) {
            guard end > start + 1 else { return }
            var maxDistance = 0.0
            var maxIndex = start
            for index in (start + 1)..<end {
                let distance = distanceMeters(
                    from: coords[index],
                    toSegmentStart: coords[start],
                    end: coords[end]
                )
                if distance > maxDistance {
                    maxDistance = distance
                    maxIndex = index
                }
            }
            guard maxDistance > toleranceMeters else { return }
            keep[maxIndex] = true
            simplifyRouteRange(coords, start: start, end: maxIndex, toleranceMeters: toleranceMeters, keep: &keep)
            simplifyRouteRange(coords, start: maxIndex, end: end, toleranceMeters: toleranceMeters, keep: &keep)
        }

        private func distanceMeters(
            from point: CLLocationCoordinate2D,
            toSegmentStart start: CLLocationCoordinate2D,
            end: CLLocationCoordinate2D
        ) -> Double {
            let originLat = point.latitude * .pi / 180
            let metersPerDegreeLat = 111_320.0
            let metersPerDegreeLng = max(1, cos(originLat) * 111_320.0)
            let px = point.longitude * metersPerDegreeLng
            let py = point.latitude * metersPerDegreeLat
            let ax = start.longitude * metersPerDegreeLng
            let ay = start.latitude * metersPerDegreeLat
            let bx = end.longitude * metersPerDegreeLng
            let by = end.latitude * metersPerDegreeLat
            let dx = bx - ax
            let dy = by - ay
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { return hypot(px - ax, py - ay) }
            let t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / lengthSquared))
            let closestX = ax + t * dx
            let closestY = ay + t * dy
            return hypot(px - closestX, py - closestY)
        }

        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            if let id = marker.userData as? UUID {
                // POI marker — find in markers list and invoke detail handler
                if let bright = parent.markers.first(where: { $0.id == id }) {
                    parent.onMarkerTap?(bright)
                    return false
                }
                // ETA pill tap — switch to the tapped route
                if parent.routePolylines.contains(where: { $0.id == id }) {
                    DispatchQueue.main.async { self.parent.onPolylineTap?(id) }
                    return true
                }
            }
            if let value = marker.userData as? String,
               value.hasPrefix("reststop:") {
                let id = String(value.dropFirst("reststop:".count))
                DispatchQueue.main.async { self.parent.onRestStopTap?(id) }
                return true
            }
            return false
        }

        func mapView(_ mapView: GMSMapView, didTapPOIWithPlaceID placeID: String, name: String, location: CLLocationCoordinate2D) {
            DispatchQueue.main.async {
                self.parent.onPOITap?(placeID, name, location)
            }
        }
    }
}


// MARK: - UIColor hex convenience init
extension UIColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s = String(s.dropFirst()) }
        var rgb: UInt64 = 0
        Scanner(string: s).scanHexInt64(&rgb)
        let r = CGFloat((rgb >> 16) & 0xFF) / 255
        let g = CGFloat((rgb >> 8)  & 0xFF) / 255
        let b = CGFloat(rgb & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}

// MARK: - Preview
#Preview {
    @Previewable @State var cam = CameraPosition.atlanta
    @Previewable @State var routes: [RoutePolyline] = []
    @Previewable @State var style = MapStyle.custom
    @Previewable @State var markers: [BrightMarker] = []
    @Previewable @State var shade: ShadeLayerData? = nil
    @Previewable @State var crime: CrimeLayerData? = nil
    @Previewable @State var bike: BikeLayerData? = nil
    @Previewable @State var aqi: AQILayerData? = nil
    @Previewable @State var restStops: RestStopLayerData? = nil
    @Previewable @State var amenities: RestStopLayerData? = nil
    @Previewable @State var mapLayers: [String: MapLayerData] = [:]
    @Previewable @State var comfortCanvas: ComfortCanvasData? = nil
    @Previewable @State var traffic = false
    @Previewable @State var viewMode = MapViewMode.standard
    @Previewable @State var travelMode = TravelMode.walking
    @Previewable @State var showLabels = false

    BrightMapsMapView(
        cameraPosition: $cam,
        routePolylines: $routes,
        fitBoundsRequest: .constant(nil),
        mapStyleJSON: $style,
        markers: $markers,
        shadeLayerData: $shade,
        crimeLayerData: $crime,
        bikeLayerData: $bike,
        aqiLayerData: $aqi,
        restStopLayerData: $restStops,
        amenitiesLayerData: $amenities,
        mapLayerData: $mapLayers,
        selectedMapLayerFeatureID: .constant(nil),
        comfortCanvasData: $comfortCanvas,
        trafficEnabled: $traffic,
        transitEnabled: .constant(false),
        bikingEnabled: .constant(false),
        mapViewMode: $viewMode,
        travelMode: $travelMode,
        showRouteLabels: $showLabels
    )
    .ignoresSafeArea()
}
