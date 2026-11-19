import CoreLocation
import GoogleMaps

final class GradeMarkerManager {
    private var markers: [GMSMarker] = []
    private weak var mapView: GMSMapView?

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    func placeMarkers(for segments: [RouteSegment]) {
        clearMarkers()

        for (index, segment) in segments.enumerated() {
            guard segment.gradeSeverity != .flat,
                  let midCoord = segment.coordinates.midpoint else { continue }

            let marker = GMSMarker(position: midCoord)
            marker.iconView = GradePillView(gradePercent: segment.gradePercent)
            marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
            marker.zIndex = 20
            marker.userData = RouteSegmentOverlayReference(index: index)
            marker.map = mapView
            markers.append(marker)
        }
    }

    func clearMarkers() {
        markers.forEach { $0.map = nil }
        markers.removeAll()
    }
}
