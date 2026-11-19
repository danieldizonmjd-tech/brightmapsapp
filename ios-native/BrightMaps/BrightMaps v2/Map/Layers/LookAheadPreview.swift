import CoreLocation
import GoogleMaps

final class LookAheadPreview {
    private var line: GMSPolyline?
    private weak var mapView: GMSMapView?
    private var pulseTimer: Timer?
    private var pulsePhase = false

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    func show(from coordinate: CLLocationCoordinate2D, aheadCoordinates: [CLLocationCoordinate2D]) {
        if let line {
            let path = GMSMutablePath()
            path.add(coordinate)
            aheadCoordinates.prefix(8).forEach { path.add($0) }
            line.path = path
            return
        }

        guard !aheadCoordinates.isEmpty else { return }

        let path = GMSMutablePath()
        path.add(coordinate)
        aheadCoordinates.prefix(8).forEach { path.add($0) }

        let polyline = GMSPolyline(path: path)
        polyline.strokeWidth = 6
        polyline.strokeColor = UIColor(hex: "#5DCAA5").withAlphaComponent(0.9)
        polyline.zIndex = 14
        polyline.map = mapView
        line = polyline

        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self, weak polyline] _ in
            guard let self, let polyline else { return }
            self.pulsePhase.toggle()
            polyline.strokeColor = UIColor(hex: "#5DCAA5").withAlphaComponent(self.pulsePhase ? 0.9 : 0.3)
        }
    }

    func hide() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        line?.map = nil
        line = nil
    }
}
