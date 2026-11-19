import UIKit

enum AmenityType: String, Codable, Equatable {
    case waterFountain = "water_fountain"
    case restroom = "restroom"
    case bench = "bench"
    case shelter = "covered_shelter"
    case transit = "transit_stop"

    var sfSymbol: String {
        switch self {
        case .waterFountain:
            return "drop.fill"
        case .restroom:
            return "figure.dress.line.vertical.figure"
        case .bench:
            return "figure.seated.side"
        case .shelter:
            return "house.fill"
        case .transit:
            return "bus.fill"
        }
    }

    var color: UIColor {
        switch self {
        case .waterFountain:
            return UIColor(hex: "#7CC2EF")
        case .restroom:
            return UIColor(hex: "#A8D5B0")
        case .bench:
            return UIColor(hex: "#D4A8D5")
        case .shelter:
            return UIColor(hex: "#5DCAA5")
        case .transit:
            return UIColor(hex: "#F0C060")
        }
    }

    var bgColor: UIColor {
        switch self {
        case .waterFountain:
            return UIColor(hex: "#0a2030")
        case .restroom:
            return UIColor(hex: "#0a2010")
        case .bench:
            return UIColor(hex: "#2a1030")
        case .shelter:
            return UIColor(hex: "#0a2810")
        case .transit:
            return UIColor(hex: "#302000")
        }
    }
}

final class AmenityPinView: UIView {
    init(type: AmenityType) {
        super.init(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        setupUI(type: type)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(type: AmenityType) {
        layer.cornerRadius = 11
        layer.borderWidth = 1.5
        layer.borderColor = type.color.withAlphaComponent(0.72).cgColor
        backgroundColor = type.bgColor

        let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let imageView = UIImageView(image: UIImage(systemName: type.sfSymbol, withConfiguration: config))
        imageView.tintColor = type.color
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18)
        ])
    }
}
