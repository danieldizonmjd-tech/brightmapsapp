import CoreLocation
import Foundation
import GoogleMaps

struct TransitStop: Codable, Identifiable, Equatable {
    let id: UUID
    let coordinate: CLLocationCoordinate2D
    let name: String
    let routeLabel: String
    let sequenceIndex: Int
    let realtimeArrivalMin: Int?

    enum CodingKeys: String, CodingKey {
        case id, coordinate, name
        case routeLabel = "route_label"
        case sequenceIndex = "sequence_index"
        case realtimeArrivalMin = "realtime_arrival_min"
    }

    init(
        id: UUID = UUID(),
        coordinate: CLLocationCoordinate2D,
        name: String,
        routeLabel: String,
        sequenceIndex: Int,
        realtimeArrivalMin: Int?
    ) {
        self.id = id
        self.coordinate = coordinate
        self.name = name
        self.routeLabel = routeLabel
        self.sequenceIndex = sequenceIndex
        self.realtimeArrivalMin = realtimeArrivalMin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        coordinate = try MapCoordinateCoding.decodeCoordinate(from: c, forKey: .coordinate)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Transit stop"
        routeLabel = try c.decodeIfPresent(String.self, forKey: .routeLabel) ?? ""
        sequenceIndex = try c.decodeIfPresent(Int.self, forKey: .sequenceIndex) ?? 0
        realtimeArrivalMin = try c.decodeIfPresent(Int.self, forKey: .realtimeArrivalMin)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try MapCoordinateCoding.encode(coordinate: coordinate, into: &c, forKey: .coordinate)
        try c.encode(name, forKey: .name)
        try c.encode(routeLabel, forKey: .routeLabel)
        try c.encode(sequenceIndex, forKey: .sequenceIndex)
        try c.encodeIfPresent(realtimeArrivalMin, forKey: .realtimeArrivalMin)
    }
}

final class TransitStopManager {
    private var markers: [GMSMarker] = []
    private weak var mapView: GMSMapView?
    private var stops: [TransitStop] = []
    private var nextStopIndex = 0

    init(mapView: GMSMapView) {
        self.mapView = mapView
    }

    func placeStops(_ stops: [TransitStop], nextStopIndex: Int) {
        clearMarkers()
        self.stops = stops
        self.nextStopIndex = nextStopIndex

        for (index, stop) in stops.enumerated() {
            let marker = GMSMarker(position: stop.coordinate)
            let isNext = index == nextStopIndex
            let isCompleted = index < nextStopIndex
            marker.iconView = transitBubble(stop: stop, isNext: isNext, isCompleted: isCompleted)
            marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
            marker.zIndex = isNext ? 21 : 17
            marker.userData = stop
            marker.map = mapView
            markers.append(marker)
        }
    }

    func updateNextStop(index: Int) {
        guard index != nextStopIndex else { return }
        placeStops(stops, nextStopIndex: index)
    }

    func clearMarkers() {
        markers.forEach { $0.map = nil }
        markers.removeAll()
    }

    private func transitBubble(stop: TransitStop, isNext: Bool, isCompleted: Bool) -> UIView {
        let size: CGFloat = isNext ? 44 : 32
        let view = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        view.layer.cornerRadius = size / 2
        view.layer.borderWidth = isNext ? 2 : 1.5

        if isCompleted {
            view.backgroundColor = UIColor(hex: "#1a2e1a").withAlphaComponent(0.5)
            view.layer.borderColor = UIColor(hex: "#5DCAA5").withAlphaComponent(0.2).cgColor
        } else if isNext {
            view.backgroundColor = UIColor(hex: "#1A6E3A")
            view.layer.borderColor = UIColor(hex: "#5DCAA5").cgColor
        } else {
            view.backgroundColor = UIColor(hex: "#1a2e1a")
            view.layer.borderColor = UIColor(hex: "#5DCAA5").withAlphaComponent(0.5).cgColor
        }

        let config = UIImage.SymbolConfiguration(pointSize: isNext ? 18 : 12, weight: .bold)
        let imageView = UIImageView(image: UIImage(systemName: "bus.fill", withConfiguration: config))
        imageView.tintColor = isCompleted ? UIColor.white.withAlphaComponent(0.3) : .white
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: isNext ? 20 : 14),
            imageView.heightAnchor.constraint(equalToConstant: isNext ? 20 : 14)
        ])

        if isNext, let eta = stop.realtimeArrivalMin {
            let badge = UILabel()
            badge.text = "\(eta)m"
            badge.font = .systemFont(ofSize: 8, weight: .black)
            badge.textColor = UIColor(hex: "#5DCAA5")
            badge.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
                badge.centerXAnchor.constraint(equalTo: view.centerXAnchor)
            ])
        }

        return view
    }
}
