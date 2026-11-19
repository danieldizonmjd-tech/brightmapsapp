import UIKit

final class ETAPinView: UIView {
    private let timeLabel = UILabel()
    private let detailLabel = UILabel()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 78, height: 44))
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        layer.cornerRadius = 13
        layer.borderWidth = 1.5
        layer.borderColor = UIColor(hex: "#5DCAA5").withAlphaComponent(0.65).cgColor
        backgroundColor = UIColor(hex: "#0d1f10")
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.24
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)

        timeLabel.font = .systemFont(ofSize: 18, weight: .black)
        timeLabel.textColor = .white
        timeLabel.textAlignment = .center
        timeLabel.adjustsFontSizeToFitWidth = true

        detailLabel.font = .systemFont(ofSize: 9, weight: .semibold)
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.45)
        detailLabel.textAlignment = .center
        detailLabel.adjustsFontSizeToFitWidth = true

        let stack = UIStackView(arrangedSubviews: [timeLabel, detailLabel])
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func update(arrivalTime: Date, remainingMinutes: Int, remainingMiles: Double) {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm"
        timeLabel.text = formatter.string(from: arrivalTime)
        detailLabel.text = "\(remainingMinutes) min . \(String(format: "%.1f", remainingMiles)) mi"
    }
}
