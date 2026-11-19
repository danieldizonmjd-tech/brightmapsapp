import CoreLocation
import GoogleMaps

final class DestinationETAPin {
    private var marker: GMSMarker?
    private let pinView = ETAPinView()
    private weak var mapView: GMSMapView?

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    func place(at coordinate: CLLocationCoordinate2D) {
        marker?.map = nil
        let marker = GMSMarker(position: coordinate)
        marker.iconView = pinView
        marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
        marker.zIndex = 22
        marker.map = mapView
        self.marker = marker
    }

    func updateETA(arrivalTime: Date, remainingMinutes: Int, remainingMiles: Double) {
        pinView.update(arrivalTime: arrivalTime, remainingMinutes: remainingMinutes, remainingMiles: remainingMiles)
        pinView.layoutIfNeeded()
    }

    func remove() {
        marker?.map = nil
        marker = nil
    }
}
