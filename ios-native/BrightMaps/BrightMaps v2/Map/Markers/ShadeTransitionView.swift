import UIKit

final class ShadeTransitionView: UIView {
    init(toExposed: Bool) {
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        setupUI(toExposed: toExposed)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(toExposed: Bool) {
        layer.cornerRadius = 15
        layer.borderWidth = 1.5
        backgroundColor = toExposed ? UIColor(hex: "#3a2800") : UIColor(hex: "#1e3a28")
        layer.borderColor = (toExposed ? UIColor(hex: "#F0C060") : UIColor(hex: "#5DCAA5")).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)

        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        let imageView = UIImageView(image: UIImage(systemName: toExposed ? "sun.max.fill" : "shadow", withConfiguration: config))
        imageView.tintColor = toExposed ? UIColor(hex: "#F0C060") : UIColor(hex: "#5DCAA5")
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 17),
            imageView.heightAnchor.constraint(equalToConstant: 17)
        ])
    }
}
