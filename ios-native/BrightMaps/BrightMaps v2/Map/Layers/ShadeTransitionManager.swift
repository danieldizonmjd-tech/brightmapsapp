import GoogleMaps

final class ShadeTransitionManager {
    private var markers: [GMSMarker] = []
    private weak var mapView: GMSMapView?
    private let shadeDeltaThreshold: Double = 40
    private var notificationObserver: NSObjectProtocol?

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    deinit {
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
        }
    }

    func startObservingShadeRefresh() {
        guard notificationObserver == nil else { return }
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .shadeDataRefreshed,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let segments = notification.object as? [RouteSegment] else { return }
            self?.placeMarkers(for: segments)
        }
    }

    func placeMarkers(for segments: [RouteSegment]) {
        clearMarkers()
        guard segments.count > 1 else { return }

        for index in 1..<segments.count {
            let previous = segments[index - 1]
            let current = segments[index]
            let delta = abs(current.shadePercent - previous.shadePercent)
            guard delta >= shadeDeltaThreshold, let coordinate = current.coordinates.first else { continue }

            let marker = GMSMarker(position: coordinate)
            marker.iconView = ShadeTransitionView(toExposed: current.shadePercent < previous.shadePercent)
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.zIndex = 19
            marker.map = mapView
            markers.append(marker)
        }
    }

    func clearMarkers() {
        markers.forEach { $0.map = nil }
        markers.removeAll()
    }
}
