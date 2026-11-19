import SwiftUI
import MapKit

// MARK: - SafetyIncidentAnnotation
final class SafetyIncidentAnnotation: NSObject, MKAnnotation {
    var coordinate: CLLocationCoordinate2D
    var severity: Float   // 0–1, higher = more severe
    var incidentType: String

    init(coordinate: CLLocationCoordinate2D, severity: Float, incidentType: String) {
        self.coordinate    = coordinate
        self.severity      = severity
        self.incidentType  = incidentType
    }
}

// MARK: - SafetyClusterAnnotation
final class SafetyClusterAnnotation: MKClusterAnnotation {
    var avgSeverity: Float {
        let members = memberAnnotations.compactMap { $0 as? SafetyIncidentAnnotation }
        guard !members.isEmpty else { return 0.5 }
        return members.reduce(0) { $0 + $1.severity } / Float(members.count)
    }
}

// MARK: - SafetyAnnotationView
final class SafetyAnnotationView: MKAnnotationView {
    static let reuseID  = "SafetyIncident"
    static let clusterID = "SafetyCluster"

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        clusteringIdentifier = Self.clusterID
        collisionMode = .circle
        configure()
    }

    required init?(coder aDecoder: NSCoder) { fatalError() }

    override var annotation: (any MKAnnotation)? {
        didSet { configure() }
    }

    private func configure() {
        guard let incident = annotation as? SafetyIncidentAnnotation else { return }
        let color = UIColor.score(incident.severity)
        let size: CGFloat = 12 + CGFloat(incident.severity) * 8

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        image = renderer.image { ctx in
            color.withAlphaComponent(0.6).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: CGSize(width: size, height: size)))
            color.setStroke()
            ctx.cgContext.setLineWidth(1.5)
            ctx.cgContext.strokeEllipse(in: CGRect(x: 1, y: 1, width: size-2, height: size-2))
        }
        centerOffset = CGPoint(x: 0, y: -size / 2)
    }
}

// MARK: - SafetyScoreView
/// Animated shield fill showing the route's safety score.
struct SafetyScoreView: View {

    let score: Float   // 0–1

    @State private var fillProgress: Float = 0
    @State private var appeared = false

    var body: some View {
        ZStack {
            // Shield base (track)
            Image(systemName: "shield.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.labelTertiary.opacity(0.12))

            // Filled shield (clipped from bottom)
            Image(systemName: "shield.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.scoreColor(for: fillProgress))
                .mask(alignment: .bottom) {
                    Rectangle()
                        .frame(height: 56 * CGFloat(fillProgress))
                }

            // Score label
            VStack(spacing: 1) {
                Text("\(Int((fillProgress * 100).rounded()))")
                    .font(.brightSmall.weight(.bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("%")
                    .font(.brightNano)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .offset(y: 4)
        }
        .frame(width: 68, height: 68)
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.reveal) {
                fillProgress = score
                appeared = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Safety score \(Int((score * 100).rounded())) percent")
    }
}

// MARK: - NightModeShift
/// Applies a warm dark palette tint and solar-aware safety re-weighting label when
/// it's nighttime. Wraps any content view.
struct NightModeShift<Content: View>: View {

    @EnvironmentObject var appState: AppState
    let content: Content
    let safetyScore: Float

    init(safetyScore: Float, @ViewBuilder content: () -> Content) {
        self.safetyScore = safetyScore
        self.content = content()
    }

    var body: some View {
        ZStack {
            content

            if appState.isNightMode {
                nightOverlay
            }
        }
    }

    private var nightOverlay: some View {
        VStack(spacing: 3) {
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "moon.stars.fill")
                    .font(.brightTiny)
                    .foregroundStyle(Color(hex: "8B9CF0"))
                Text(safetyScore > 0.65 ? "Well-lit route" : "Low lighting — stay alert")
                    .font(.brightNano.weight(.medium))
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.darkCard.opacity(0.85))
            .clipShape(Capsule())
        }
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

// MARK: - ToastView
/// Small ephemeral notification that auto-dismisses after a configurable delay.
struct ToastView: View {

    var message: String
    var systemImage: String = "info.circle.fill"
    var tint: Color = .safeGreen
    var autoDismissSeconds: Double = 3.0

    @State private var visible = false
    var onDismiss: (() -> Void)?

    var body: some View {
        Group {
            if visible {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .font(.brightSmall)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.brightCaption.weight(.medium))
                        .foregroundStyle(Color.labelPrimary)
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .background(Color.cardBackground, in: Capsule())
                .shadow(color: ShadowToken.float.color, radius: 12, x: 0, y: 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task {
                    try? await Task.sleep(nanoseconds: UInt64(autoDismissSeconds * 1_000_000_000))
                    withAnimation(BrightMapsTheme.Anim.spring) {
                        visible = false
                        onDismiss?()
                    }
                }
            }
        }
        .animation(BrightMapsTheme.Anim.spring, value: visible)
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.spring) { visible = true }
        }
    }
}

// MARK: - SafetyMapAnnotations (coordinator helper)
/// Wires SafetyAnnotationView into a MapKit delegate. Use inside BrightMapsMapView or
/// a separate MKMapView wrapper.
struct SafetyAnnotationCoordinator {
    static func annotationView(for annotation: any MKAnnotation,
                               in mapView: MKMapView) -> MKAnnotationView? {
        if annotation is SafetyIncidentAnnotation {
            let view = mapView.dequeueReusableAnnotationView(
                withIdentifier: SafetyAnnotationView.reuseID,
                for: annotation) as? SafetyAnnotationView
                ?? SafetyAnnotationView(annotation: annotation, reuseIdentifier: SafetyAnnotationView.reuseID)
            view.annotation = annotation
            return view
        }
        if let cluster = annotation as? MKClusterAnnotation {
            let avg = cluster.memberAnnotations
                .compactMap { $0 as? SafetyIncidentAnnotation }
                .reduce(0) { $0 + $1.severity } / Float(max(1, cluster.memberAnnotations.count))
            let view = MKMarkerAnnotationView(annotation: annotation,
                                              reuseIdentifier: "cluster")
            view.markerTintColor = UIColor.score(avg)
            view.glyphText = "\(cluster.memberAnnotations.count)"
            return view
        }
        return nil
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.sheetBackground.ignoresSafeArea()
        VStack(spacing: Spacing.lg) {
            SafetyScoreView(score: 0.78)
            AQIRouteBadge(routeAQI: 42, ambientAQI: 60)
            ToastView(message: "Night mode: adjusted safety weighting")
        }
        .padding()
    }
    .environmentObject(AppState())
}
