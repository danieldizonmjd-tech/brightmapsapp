import GoogleMaps
import UIKit

final class RouteSegmentInspector: NSObject {
    private weak var parentViewController: UIViewController?
    private var segments: [RouteSegment] = []
    private var cardView: SegmentInspectorCard?
    private weak var bottomConstraint: NSLayoutConstraint?

    init(parentViewController: UIViewController?) {
        self.parentViewController = parentViewController
    }

    func updateParentViewController(_ viewController: UIViewController?) {
        parentViewController = viewController
    }

    func loadSegments(_ segments: [RouteSegment]) {
        self.segments = segments
    }

    func inspect(segmentIndex: Int) {
        guard segmentIndex < segments.count else { return }
        show(segment: segments[segmentIndex], index: segmentIndex)
    }

    private func show(segment: RouteSegment, index: Int) {
        dismissCard()
        guard let parent = parentViewController else { return }

        let card = SegmentInspectorCard(segment: segment, segmentIndex: index)
        card.onDismiss = { [weak self] in self?.dismissCard() }
        card.translatesAutoresizingMaskIntoConstraints = false
        parent.view.addSubview(card)

        let cardHeight: CGFloat = 200
        let bottom = card.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor, constant: cardHeight)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor, constant: -16),
            card.heightAnchor.constraint(equalToConstant: cardHeight),
            bottom
        ])
        parent.view.layoutIfNeeded()

        bottom.constant = -120
        UIView.animate(
            withDuration: 0.38,
            delay: 0,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0.5
        ) {
            parent.view.layoutIfNeeded()
        }

        cardView = card
        bottomConstraint = bottom
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak card] in
            guard self?.cardView === card else { return }
            self?.dismissCard()
        }
    }

    func dismissCard() {
        guard let card = cardView else { return }
        UIView.animate(withDuration: 0.25, animations: {
            card.transform = CGAffineTransform(translationX: 0, y: 220)
        }) { _ in
            card.removeFromSuperview()
        }
        cardView = nil
        bottomConstraint = nil
    }
}

final class SegmentInspectorCard: UIView {
    var onDismiss: (() -> Void)?
    private let segment: RouteSegment
    private let index: Int

    init(segment: RouteSegment, segmentIndex: Int) {
        self.segment = segment
        self.index = segmentIndex
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backgroundColor = UIColor(hex: "#0d1f10")
        layer.cornerRadius = 20
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 6)

        let handle = UIView()
        handle.backgroundColor = UIColor.white.withAlphaComponent(0.2)
        handle.layer.cornerRadius = 2
        handle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(handle)

        let shadeLabel = makeLabel("\(Int(segment.shadePercent))% shade", size: 15, weight: .black, color: shadeColor)
        let gradeLabel = makeLabel(gradeString, size: 13, weight: .bold, color: gradeColor)
        let titleSpacer = UIView()
        titleSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let titleStack = UIStackView(arrangedSubviews: [shadeLabel, titleSpacer, gradeLabel])
        titleStack.axis = .horizontal
        titleStack.alignment = .center

        let detailStack = UIStackView(arrangedSubviews: [
            detailRow(icon: "road.lanes", label: "Surface", value: segment.surfaceType.rawValue.capitalized),
            detailRow(icon: "waveform", label: "Noise", value: "\(segment.noiseDB) dB"),
            detailRow(icon: "aqi.medium", label: "Air", value: "AQI \(segment.aqiEstimate)"),
            detailRow(icon: "leaf.fill", label: "Canopy", value: "\(Int(segment.canopyPercent))%")
        ])
        detailStack.axis = .horizontal
        detailStack.distribution = .fillEqually
        detailStack.spacing = 0

        let outerStack = UIStackView(arrangedSubviews: [titleStack, detailStack])
        outerStack.axis = .vertical
        outerStack.spacing = 12
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outerStack)

        NSLayoutConstraint.activate([
            handle.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            handle.centerXAnchor.constraint(equalTo: centerXAnchor),
            handle.widthAnchor.constraint(equalToConstant: 36),
            handle.heightAnchor.constraint(equalToConstant: 4),
            outerStack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            outerStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16)
        ])

        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismissed))
        swipe.direction = .down
        addGestureRecognizer(swipe)
    }

    @objc private func dismissed() {
        onDismiss?()
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: UIFont.Weight, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.numberOfLines = 1
        return label
    }

    private func detailRow(icon: String, label: String, value: String) -> UIView {
        let container = UIView()
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let imageView = UIImageView(image: UIImage(systemName: icon, withConfiguration: config))
        imageView.tintColor = UIColor.white.withAlphaComponent(0.4)
        imageView.contentMode = .scaleAspectFit

        let title = UILabel()
        title.text = label
        title.font = .systemFont(ofSize: 9, weight: .semibold)
        title.textColor = UIColor.white.withAlphaComponent(0.35)

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = .systemFont(ofSize: 12, weight: .bold)
        valueLabel.textColor = .white
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.75

        let stack = UIStackView(arrangedSubviews: [imageView, title, valueLabel])
        stack.axis = .vertical
        stack.spacing = 3
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18)
        ])
        return container
    }

    private var shadeColor: UIColor {
        switch segment.shadeCoverage {
        case .shaded:
            return UIColor(hex: "#5DCAA5")
        case .partial:
            return UIColor(hex: "#F0C060")
        case .exposed:
            return UIColor(hex: "#EF9080")
        }
    }

    private var gradeColor: UIColor {
        switch segment.gradeSeverity {
        case .flat:
            return UIColor.white.withAlphaComponent(0.4)
        case .moderate:
            return UIColor(hex: "#5DCAA5")
        case .steep:
            return UIColor(hex: "#F0C060")
        case .extreme:
            return UIColor(hex: "#EF9080")
        }
    }

    private var gradeString: String {
        let absGrade = Swift.abs(segment.gradePercent)
        guard absGrade >= 0.5 else { return "flat" }
        return String(format: "%@ %.1f%%", segment.gradePercent > 0 ? "up" : "down", absGrade)
    }
}
