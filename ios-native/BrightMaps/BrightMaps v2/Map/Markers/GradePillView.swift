import UIKit

final class GradePillView: UIView {
    private let label = UILabel()
    private let arrowView = UIImageView()

    init(gradePercent: Double) {
        super.init(frame: CGRect(x: 0, y: 0, width: 54, height: 26))
        setupUI(gradePercent: gradePercent)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(gradePercent: Double) {
        let isUphill = gradePercent >= 0
        let absGrade = Swift.abs(gradePercent)
        let severity: RouteSegment.GradeSeverity = absGrade >= 12 ? .extreme : absGrade >= 8 ? .steep : .moderate
        let colors = pillColors(severity: severity)

        backgroundColor = colors.bg
        layer.cornerRadius = 9
        layer.borderWidth = 1
        layer.borderColor = colors.border.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)

        let config = UIImage.SymbolConfiguration(pointSize: 9, weight: .black)
        arrowView.image = UIImage(systemName: isUphill ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill", withConfiguration: config)
        arrowView.tintColor = colors.text
        arrowView.contentMode = .scaleAspectFit

        label.text = String(format: "%.0f%%", absGrade)
        label.font = .systemFont(ofSize: 11, weight: .black)
        label.textColor = colors.text

        let stack = UIStackView(arrangedSubviews: [arrowView, label])
        stack.axis = .horizontal
        stack.spacing = 3
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            arrowView.widthAnchor.constraint(equalToConstant: 10),
            arrowView.heightAnchor.constraint(equalToConstant: 10)
        ])
    }

    private func pillColors(severity: RouteSegment.GradeSeverity) -> (bg: UIColor, border: UIColor, text: UIColor) {
        switch severity {
        case .flat, .moderate:
            return (UIColor(hex: "#1e3a28"), UIColor(hex: "#5DCAA5"), UIColor(hex: "#5DCAA5"))
        case .steep:
            return (UIColor(hex: "#3a2800"), UIColor(hex: "#F0C060"), UIColor(hex: "#F0C060"))
        case .extreme:
            return (UIColor(hex: "#3a1a0a"), UIColor(hex: "#EF9080"), UIColor(hex: "#EF9080"))
        }
    }
}
