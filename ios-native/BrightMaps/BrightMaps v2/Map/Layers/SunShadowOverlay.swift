import GoogleMaps

final class SunShadowOverlay {
    private var polygons: [GMSPolygon] = []
    private weak var mapView: GMSMapView?
    private var latestSegments: [RouteSegment] = []
    private var notificationObserver: NSObjectProtocol?

    var opacity: Double = 0.28
    private let minimumZoomForDisplay: Float = 16.0

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    deinit {
        stopObservingShadeRefresh()
    }

    func startObservingShadeRefresh() {
        guard notificationObserver == nil else { return }
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .shadeDataRefreshed,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let segments = notification.object as? [RouteSegment] else { return }
            self?.updateFromSegments(segments)
        }
    }

    func stopObservingShadeRefresh() {
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
            self.notificationObserver = nil
        }
    }

    func updatePolygons(_ shadows: [ShadowPolygon]) {
        latestSegments = []
        clearPolygons()
        guard let mapView, mapView.camera.zoom >= minimumZoomForDisplay else { return }

        for shadow in shadows {
            let polygon = GMSPolygon(path: shadow.toGMSPath())
            polygon.holes = shadow.holesToGMSPaths()
            polygon.fillColor = UIColor.black.withAlphaComponent(opacity)
            polygon.strokeWidth = 0
            polygon.zIndex = 1
            polygon.map = mapView
            polygons.append(polygon)
        }
    }

    func updateFromSegments(_ segments: [RouteSegment]) {
        latestSegments = segments
        clearPolygons()
        guard let mapView, mapView.camera.zoom >= minimumZoomForDisplay else { return }

        for segment in segments {
            guard let geoJSONString = segment.shadowPolygonGeoJSON,
                  let data = geoJSONString.data(using: .utf8),
                  let paths = gmsPathsFromGeoJSON(data) else { continue }

            for path in paths {
                let polygon = GMSPolygon(path: path)
                polygon.fillColor = UIColor.black.withAlphaComponent(opacity)
                polygon.strokeWidth = 0
                polygon.zIndex = 1
                polygon.map = mapView
                polygons.append(polygon)
            }
        }
    }

    func clearPolygons() {
        polygons.forEach { $0.map = nil }
        polygons.removeAll()
    }

    func handleZoomChange(zoom: Float) {
        if zoom < minimumZoomForDisplay {
            polygons.forEach { $0.map = nil }
        } else if polygons.isEmpty, !latestSegments.isEmpty {
            updateFromSegments(latestSegments)
        } else {
            polygons.forEach { $0.map = mapView }
        }
    }

    private func gmsPathsFromGeoJSON(_ data: Data) -> [GMSPath]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return nil }

        switch type {
        case "Polygon":
            guard let coordinates = json["coordinates"] as? [[[Double]]] else { return nil }
            return coordinates.first.map { [gmsPathFromRing($0)] }
        case "MultiPolygon":
            guard let polygons = json["coordinates"] as? [[[[Double]]]] else { return nil }
            return polygons.compactMap { polygon in
                guard let exterior = polygon.first else { return nil }
                return gmsPathFromRing(exterior)
            }
        default:
            return nil
        }
    }

    private func gmsPathFromRing(_ ring: [[Double]]) -> GMSPath {
        let path = GMSMutablePath()
        for coord in ring {
            guard coord.count >= 2 else { continue }
            path.addLatitude(coord[1], longitude: coord[0])
        }
        return path
    }
}
