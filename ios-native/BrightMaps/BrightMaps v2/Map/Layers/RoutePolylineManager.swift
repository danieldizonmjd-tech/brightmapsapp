import CoreLocation
import GoogleMaps

final class RoutePolylineManager {
    private weak var mapView: GMSMapView?
    private var segmentPolylines: [(base: GMSPolyline, main: GMSPolyline, shimmer: GMSPolyline)] = []
    private var progressTrail: GMSPolyline?
    private var lookAheadLine: GMSPolyline?
    private var segments: [RouteSegment] = []

    private enum ZIndex: Int32 {
        case routeBase = 10
        case routeMain = 11
        case routeShimmer = 12
        case progressTrail = 13
        case lookAhead = 14
    }

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    @discardableResult
    func drawRoute(segments: [RouteSegment]) -> [ObjectIdentifier: Int] {
        clear()
        self.segments = segments
        let indexByPolyline: [ObjectIdentifier: Int] = [:]

        for segment in segments {
            guard segment.coordinates.count >= 2 else { continue }
            let path = GMSMutablePath()
            segment.coordinates.forEach { path.add($0) }

            let base = GMSPolyline(path: path)
            base.strokeWidth = 12
            base.strokeColor = UIColor(hex: "#0a1a0d").withAlphaComponent(0.85)
            base.zIndex = ZIndex.routeBase.rawValue
            base.isTappable = false
            base.map = mapView

            let main = GMSPolyline(path: path)
            main.strokeWidth = 8
            main.strokeColor = strokeColor(for: segment)
            main.zIndex = ZIndex.routeMain.rawValue
            main.isTappable = false
            main.map = mapView

            let shimmer = GMSPolyline(path: path)
            shimmer.strokeWidth = 2
            shimmer.strokeColor = .clear
            shimmer.zIndex = ZIndex.routeShimmer.rawValue
            shimmer.isTappable = false

            segmentPolylines.append((base, main, shimmer))
        }

        return indexByPolyline
    }

    func updateProgress(currentCoordinate: CLLocationCoordinate2D, completedCoordinates: [CLLocationCoordinate2D]) {
        guard !completedCoordinates.isEmpty else { return }

        let path = GMSMutablePath()
        completedCoordinates.forEach { path.add($0) }
        path.add(currentCoordinate)

        let trail = progressTrail ?? GMSPolyline()
        trail.path = path
        trail.strokeWidth = 4
        trail.strokeColor = UIColor.white.withAlphaComponent(0.35)
        trail.zIndex = ZIndex.progressTrail.rawValue
        trail.spans = [
            GMSStyleSpan(style: GMSStrokeStyle.solidColor(UIColor.white.withAlphaComponent(0.35)), segments: 2),
            GMSStyleSpan(style: GMSStrokeStyle.solidColor(.clear), segments: 1.5)
        ]
        if trail.map == nil { trail.map = mapView }
        progressTrail = trail
    }

    func showLookAheadPreview(from coordinate: CLLocationCoordinate2D, aheadCoordinates: [CLLocationCoordinate2D]) {
        lookAheadLine?.map = nil
        guard !aheadCoordinates.isEmpty else { return }

        let path = GMSMutablePath()
        path.add(coordinate)
        aheadCoordinates.prefix(5).forEach { path.add($0) }

        let line = GMSPolyline(path: path)
        line.strokeWidth = 5
        line.strokeColor = aheadBaseColor(aheadCoordinates: aheadCoordinates).withAlphaComponent(0.75)
        line.zIndex = ZIndex.lookAhead.rawValue
        line.map = mapView
        lookAheadLine = line

        animateLookAheadPulse(line: line, baseColor: aheadBaseColor(aheadCoordinates: aheadCoordinates))
    }

    func hideLookAheadPreview() {
        lookAheadLine?.map = nil
        lookAheadLine = nil
        lookAheadTimer?.invalidate()
    }

    func highlightSegment(at index: Int) {
        guard index < segmentPolylines.count else { return }
        let original = segmentPolylines[index].main.strokeColor
        segmentPolylines[index].main.strokeColor = .white
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, index < self.segmentPolylines.count else { return }
            self.segmentPolylines[index].main.strokeColor = original
        }
    }

    func clear() {
        segmentPolylines.forEach {
            $0.base.map = nil
            $0.main.map = nil
            $0.shimmer.map = nil
        }
        segmentPolylines.removeAll()
        progressTrail?.map = nil
        lookAheadLine?.map = nil
        lookAheadTimer?.invalidate()
        segments.removeAll()
    }

    private var lookAheadTimer: Timer?
    private var lookAheadPhase = false

    private func animateLookAheadPulse(line: GMSPolyline, baseColor: UIColor) {
        lookAheadTimer?.invalidate()
        lookAheadTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self, weak line] _ in
            guard let self, let line else { return }
            self.lookAheadPhase.toggle()
            line.strokeColor = baseColor.withAlphaComponent(self.lookAheadPhase ? 0.9 : 0.35)
        }
    }

    private func aheadBaseColor(aheadCoordinates: [CLLocationCoordinate2D]) -> UIColor {
        guard let first = aheadCoordinates.first,
              let nearest = segments.min(by: {
                  ($0.coordinates.midpoint?.distance(to: first) ?? .greatestFiniteMagnitude)
                    < ($1.coordinates.midpoint?.distance(to: first) ?? .greatestFiniteMagnitude)
              }) else {
            return UIColor(hex: "#5DCAA5")
        }
        return strokeColor(for: nearest)
    }

    private func strokeColor(for segment: RouteSegment) -> UIColor {
        if segment.shadeConfidence <= 0, segment.shadeSource.normalized == .none {
            return UIColor(hex: "#2FE38A")
        }
        let grade = abs(segment.gradePercent)
        switch segment.shadeCoverage {
        case .shaded:
            return grade > 8 ? UIColor(hex: "#1D9E75") : UIColor(hex: "#5DCAA5")
        case .partial:
            return grade > 8 ? UIColor(hex: "#EF9080") : UIColor(hex: "#F0C060")
        case .exposed:
            if grade > 12 { return UIColor(hex: "#E24B4A") }
            if grade > 8 { return UIColor(hex: "#EF9080") }
            return UIColor(hex: "#F0C060")
        }
    }
}

struct RouteSegmentOverlayReference {
    let index: Int
}
