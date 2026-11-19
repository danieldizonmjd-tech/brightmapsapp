import CoreLocation
import GoogleMaps
import UIKit

final class ComfortHaloMarker {
    private var marker: GMSMarker?
    private let puckView = ComfortHaloPuckView()
    private weak var mapView: GMSMapView?

    init(mapView: GMSMapView) {
        self.mapView = mapView
        setupMarker()
    }

    private func setupMarker() {
        let marker = GMSMarker()
        marker.iconView = puckView
        marker.groundAnchor = CGPoint(x: 0.5, y: 0.35)
        marker.zIndex = 1_000
        marker.isFlat = true
        marker.title = "Current location"
        marker.map = mapView
        self.marker = marker
    }

    func update(coordinate: CLLocationCoordinate2D, heading: Double, comfortScore: Int) {
        if marker == nil {
            setupMarker()
        }
        marker?.position = coordinate
        marker?.rotation = heading
        puckView.updateComfort(score: comfortScore)
    }

    func remove() {
        marker?.map = nil
        marker = nil
    }
}

final class ComfortHaloPuckView: UIView {
    private let haloRing = UIView()
    private let outerRing = UIView()
    private let innerDot = UIView()
    private let labelPill = UIView()
    private let label = UILabel()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 74, height: 78))
        setupUI()
        startPulseAnimation()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        haloRing.frame = CGRect(x: 13, y: 3, width: 48, height: 48)
        haloRing.layer.cornerRadius = 24
        haloRing.layer.borderWidth = 3
        haloRing.backgroundColor = .clear
        haloRing.layer.borderColor = UIColor(hex: "#5DCAA5").withAlphaComponent(0.8).cgColor
        addSubview(haloRing)

        outerRing.frame = CGRect(x: 24, y: 14, width: 26, height: 26)
        outerRing.layer.cornerRadius = 13
        outerRing.backgroundColor = .white
        outerRing.layer.shadowColor = UIColor.black.cgColor
        outerRing.layer.shadowOpacity = 0.3
        outerRing.layer.shadowRadius = 4
        outerRing.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(outerRing)

        innerDot.frame = CGRect(x: 28, y: 18, width: 18, height: 18)
        innerDot.layer.cornerRadius = 9
        innerDot.backgroundColor = UIColor(hex: "#1164FF")
        addSubview(innerDot)

        labelPill.frame = CGRect(x: 8, y: 50, width: 58, height: 24)
        labelPill.layer.cornerRadius = 12
        labelPill.backgroundColor = UIColor.white.withAlphaComponent(0.96)
        labelPill.layer.borderColor = UIColor(hex: "#1164FF").withAlphaComponent(0.35).cgColor
        labelPill.layer.borderWidth = 1
        labelPill.layer.shadowColor = UIColor.black.cgColor
        labelPill.layer.shadowOpacity = 0.16
        labelPill.layer.shadowRadius = 4
        labelPill.layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(labelPill)

        label.frame = labelPill.bounds
        label.text = "You"
        label.textColor = UIColor(hex: "#12333A")
        label.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        label.textAlignment = .center
        labelPill.addSubview(label)
    }

    func updateComfort(score: Int) {
        let color: UIColor
        switch score {
        case 75...:
            color = UIColor(hex: "#5DCAA5")
        case 55..<75:
            color = UIColor(hex: "#A8D5B0")
        case 35..<55:
            color = UIColor(hex: "#F0C060")
        case 20..<35:
            color = UIColor(hex: "#EF9080")
        default:
            color = UIColor(hex: "#E24B4A")
        }
        UIView.animate(withDuration: 0.5) {
            self.haloRing.layer.borderColor = color.withAlphaComponent(0.8).cgColor
            self.labelPill.layer.borderColor = color.withAlphaComponent(0.5).cgColor
        }
    }

    private func startPulseAnimation() {
        UIView.animate(
            withDuration: 2.0,
            delay: 0,
            options: [.repeat, .autoreverse, .allowUserInteraction],
            animations: {
                self.haloRing.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
                self.haloRing.layer.opacity = 0.5
            }
        )
    }
}
