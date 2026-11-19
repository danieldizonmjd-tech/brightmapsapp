// Requires Google Maps iOS SDK via CocoaPods — see Podfile
// API key loaded from GoogleService-Info.plist — call GMSServices.provideAPIKey before map init
import SwiftUI
import CoreLocation

#if canImport(GoogleMaps)
import GoogleMaps

// MARK: - BrightMarker
struct BrightMarker: Identifiable, Equatable {
    var id: UUID
    var coordinate: CLLocationCoordinate2D
    var title: String
    var category: String
    var color: Color
}

// MARK: - BrightMapsMapView (Google Maps)
struct BrightMapsMapView: UIViewRepresentable {
    @Binding var cameraPosition: CameraPosition
    @Binding var polylineCoords: [CLLocationCoordinate2D]
    @Binding var mapStyleJSON: String
    @Binding var markers: [BrightMarker]
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    var onMarkerTap: ((BrightMarker) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> GMSMapView {
        let camera = GMSCameraPosition.camera(
            withLatitude: cameraPosition.latitude,
            longitude: cameraPosition.longitude,
            zoom: cameraPosition.zoom
        )
        let mapView = GMSMapView(frame: .zero, camera: camera)
        mapView.delegate = context.coordinator

        if let style = try? GMSMapStyle(jsonString: mapStyleJSON) {
            mapView.mapStyle = style
        }

        mapView.isMyLocationEnabled = false  // using custom user location marker
        mapView.settings.myLocationButton = false
        mapView.settings.compassButton = false
        mapView.padding = UIEdgeInsets(top: 0, left: 0, bottom: 200, right: 0)

        context.coordinator.mapView = mapView
        return mapView
    }

    func updateUIView(_ mapView: GMSMapView, context: Context) {
        // Update map style if changed
        if context.coordinator.lastStyleJSON != mapStyleJSON {
            if let style = try? GMSMapStyle(jsonString: mapStyleJSON) {
                mapView.mapStyle = style
            }
            context.coordinator.lastStyleJSON = mapStyleJSON
        }

        // Update camera if changed
        let cp = cameraPosition
        if context.coordinator.lastCameraPosition != cp {
            let gmsCamera = GMSCameraPosition.camera(
                withLatitude: cp.latitude,
                longitude: cp.longitude,
                zoom: cp.zoom,
                bearing: cp.bearing,
                viewingAngle: cp.viewingAngle
            )
            mapView.animate(to: gmsCamera)
            context.coordinator.lastCameraPosition = cp
        }

        // Redraw gradient polyline
        if context.coordinator.lastPolylineCoords != polylineCoords {
            context.coordinator.drawGradientPolyline(on: mapView, coords: polylineCoords)
            context.coordinator.lastPolylineCoords = polylineCoords
        }

        // Update markers
        context.coordinator.updateMarkers(on: mapView, markers: markers)
    }

    // MARK: - Coordinator
    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: BrightMapsMapView
        weak var mapView: GMSMapView?

        var lastStyleJSON: String = ""
        var lastCameraPosition: CameraPosition = .atlanta
        var lastPolylineCoords: [CLLocationCoordinate2D] = []
        var polylineSegments: [GMSPolyline] = []
        var gmsMarkerCache: [UUID: GMSMarker] = [:]

        init(_ parent: BrightMapsMapView) {
            self.parent = parent
        }

        // MARK: Gradient polyline (amber → forestGreen)
        func drawGradientPolyline(on mapView: GMSMapView, coords: [CLLocationCoordinate2D]) {
            polylineSegments.forEach { $0.map = nil }
            polylineSegments = []

            guard coords.count >= 2 else { return }

            let amberUI = UIColor(red: 0.91, green: 0.64, blue: 0.21, alpha: 1)
            let greenUI = UIColor(red: 0.106, green: 0.263, blue: 0.196, alpha: 1)

            let totalSegments = coords.count - 1
            for i in 0..<totalSegments {
                let fraction = totalSegments > 1 ? CGFloat(i) / CGFloat(totalSegments - 1) : 0
                let segColor = interpolateColor(from: amberUI, to: greenUI, fraction: fraction)
                let path = GMSMutablePath()
                path.add(coords[i])
                path.add(coords[i + 1])
                let polyline = GMSPolyline(path: path)
                polyline.strokeWidth = 5
                polyline.strokeColor = segColor
                polyline.geodesic = true
                polyline.map = mapView
                polylineSegments.append(polyline)
            }
        }

        private func interpolateColor(from c1: UIColor, to c2: UIColor, fraction: CGFloat) -> UIColor {
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            c2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return UIColor(
                red:   r1 + (r2 - r1) * fraction,
                green: g1 + (g2 - g1) * fraction,
                blue:  b1 + (b2 - b1) * fraction,
                alpha: a1 + (a2 - a1) * fraction
            )
        }

        // MARK: Marker management
        func updateMarkers(on mapView: GMSMapView, markers: [BrightMarker]) {
            let newIDs = Set(markers.map { $0.id })
            // Remove stale
            for (id, gmsMarker) in gmsMarkerCache where !newIDs.contains(id) {
                gmsMarker.map = nil
                gmsMarkerCache.removeValue(forKey: id)
            }
            // Add / update
            for marker in markers {
                if let existing = gmsMarkerCache[marker.id] {
                    existing.position = marker.coordinate
                } else {
                    let gms = GMSMarker(position: marker.coordinate)
                    gms.title = marker.title
                    gms.icon = teardropIcon(color: UIColor(marker.color))
                    gms.userData = marker.id
                    gms.map = mapView
                    gmsMarkerCache[marker.id] = gms
                }
            }
        }

        private func teardropIcon(color: UIColor) -> UIImage {
            let size = CGSize(width: 36, height: 44)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let cgCtx = ctx.cgContext
                let cx = size.width / 2
                let r: CGFloat = 16
                let pinPath = UIBezierPath()
                // Circle top portion
                pinPath.addArc(withCenter: CGPoint(x: cx, y: r), radius: r,
                               startAngle: .pi, endAngle: 0, clockwise: true)
                // Teardrop point
                pinPath.addQuadCurve(to: CGPoint(x: cx, y: size.height - 4),
                                     controlPoint: CGPoint(x: cx + r, y: r * 2.4))
                pinPath.addQuadCurve(to: CGPoint(x: cx - r, y: r),
                                     controlPoint: CGPoint(x: cx - r, y: r * 2.4))
                pinPath.close()
                color.setFill()
                pinPath.fill()
                // Leaf icon in center
                UIColor.white.setStroke()
                let leafPath = UIBezierPath()
                leafPath.move(to: CGPoint(x: cx, y: r - 6))
                leafPath.addCurve(to: CGPoint(x: cx, y: r + 6),
                                  controlPoint1: CGPoint(x: cx + 7, y: r - 2),
                                  controlPoint2: CGPoint(x: cx + 7, y: r + 2))
                leafPath.addCurve(to: CGPoint(x: cx, y: r - 6),
                                  controlPoint1: CGPoint(x: cx - 7, y: r + 2),
                                  controlPoint2: CGPoint(x: cx - 7, y: r - 2))
                leafPath.lineWidth = 1.5
                cgCtx.setShadow(offset: .zero, blur: 0)
                leafPath.stroke()
            }
        }

        // MARK: GMSMapViewDelegate
        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            parent.onMapTap?(coordinate)
        }

        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            if let id = marker.userData as? UUID,
               let bright = parent.markers.first(where: { $0.id == id }) {
                parent.onMarkerTap?(bright)
            }
            return false
        }
    }
}

#else

// MARK: - BrightMarker (fallback)
struct BrightMarker: Identifiable, Equatable {
    var id: UUID
    var coordinate: CLLocationCoordinate2D
    var title: String
    var category: String
    var color: Color
}

// MARK: - BrightMapsMapView (placeholder — Google Maps SDK not available)
struct BrightMapsMapView: View {
    @Binding var cameraPosition: CameraPosition
    @Binding var polylineCoords: [CLLocationCoordinate2D]
    @Binding var mapStyleJSON: String
    @Binding var markers: [BrightMarker]
    var onMapTap: ((CLLocationCoordinate2D) -> Void)?
    var onMarkerTap: ((BrightMarker) -> Void)?

    var body: some View {
        ZStack {
            // Placeholder map canvas
            LinearGradient(
                colors: [Color(hex: "C8D8B4"), Color(hex: "B8D4E8"), Color(hex: "F5F0E8")],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            // Grid lines simulating map tiles
            Canvas { context, size in
                let step: CGFloat = 60
                var x: CGFloat = 0
                while x < size.width {
                    context.stroke(
                        Path { p in p.move(to: .init(x: x, y: 0)); p.addLine(to: .init(x: x, y: size.height)) },
                        with: .color(.white.opacity(0.4)), lineWidth: 0.5
                    )
                    x += step
                }
                var y: CGFloat = 0
                while y < size.height {
                    context.stroke(
                        Path { p in p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: size.width, y: y)) },
                        with: .color(.white.opacity(0.4)), lineWidth: 0.5
                    )
                    y += step
                }
            }

            VStack(spacing: 8) {
                Image(systemName: "map.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.forestGreen.opacity(0.5))
                Text("Google Maps SDK required")
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
                Text("Add pod 'GoogleMaps' and run pod install")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
    }
}

#endif

// MARK: - Preview
#Preview {
    @Previewable @State var cam = CameraPosition.atlanta
    @Previewable @State var coords: [CLLocationCoordinate2D] = []
    @Previewable @State var style = MapStyle.custom
    @Previewable @State var markers: [BrightMarker] = []

    BrightMapsMapView(
        cameraPosition: $cam,
        polylineCoords: $coords,
        mapStyleJSON: $style,
        markers: $markers
    )
    .ignoresSafeArea()
}
