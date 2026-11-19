import SwiftUI
import GoogleMaps

// MARK: - CityBBoxMapPreview
// A small, non-interactive embedded map showing a verified city's real
// street/terrain tiles with its ingest bounding box drawn on top — replaces
// the earlier abstract grid-and-rectangle placeholder with the actual city,
// so "verified coverage" reads as a real place instead of a diagram.

struct CityBBoxMapPreview: UIViewRepresentable {
    let city: VerifiedShadeCity
    @Environment(\.colorScheme) private var colorScheme

    final class Coordinator {
        var lastCitySlug: String?
        var polygon: GMSPolygon?
        var marker: GMSMarker?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        options.frame = .zero
        let mapView = GMSMapView(options: options)
        mapView.isUserInteractionEnabled = false
        mapView.settings.scrollGestures = false
        mapView.settings.zoomGestures = false
        mapView.settings.rotateGestures = false
        mapView.settings.tiltGestures = false
        mapView.settings.myLocationButton = false
        mapView.settings.compassButton = false
        mapView.isBuildingsEnabled = false
        mapView.isIndoorEnabled = false
        mapView.isMyLocationEnabled = false
        applyStyle(to: mapView)
        addBBoxOverlay(to: mapView, coordinator: context.coordinator)
        fitCamera(mapView, animated: false)
        context.coordinator.lastCitySlug = city.slug
        return mapView
    }

    func updateUIView(_ mapView: GMSMapView, context: Context) {
        applyStyle(to: mapView)
        // makeUIView only runs once per map instance — when the Picker
        // selects a different city, this is the only place the overlay
        // and camera get a chance to move to it.
        guard context.coordinator.lastCitySlug != city.slug else { return }
        context.coordinator.lastCitySlug = city.slug
        addBBoxOverlay(to: mapView, coordinator: context.coordinator)
        fitCamera(mapView, animated: true)
    }

    private func applyStyle(to mapView: GMSMapView) {
        let json = colorScheme == .dark ? MapStyle.dark : MapStyle.custom
        mapView.mapStyle = try? GMSMapStyle(jsonString: json)
    }

    private func addBBoxOverlay(to mapView: GMSMapView, coordinator: Coordinator) {
        coordinator.polygon?.map = nil
        coordinator.marker?.map = nil

        let sw = CLLocationCoordinate2D(latitude: city.minLat, longitude: city.minLon)
        let nw = CLLocationCoordinate2D(latitude: city.maxLat, longitude: city.minLon)
        let ne = CLLocationCoordinate2D(latitude: city.maxLat, longitude: city.maxLon)
        let se = CLLocationCoordinate2D(latitude: city.minLat, longitude: city.maxLon)

        let path = GMSMutablePath()
        path.add(sw); path.add(nw); path.add(ne); path.add(se); path.add(sw)

        let polygon = GMSPolygon(path: path)
        polygon.fillColor = UIColor(Color.forestGreen).withAlphaComponent(0.12)
        polygon.strokeColor = UIColor(Color.forestGreen)
        polygon.strokeWidth = 2.5
        polygon.map = mapView
        coordinator.polygon = polygon

        let center = GMSMarker(position: CLLocationCoordinate2D(latitude: city.centerLat, longitude: city.centerLon))
        center.icon = GMSMarker.markerImage(with: UIColor(Color.forestGreen))
        center.iconView = dotView()
        center.map = mapView
        coordinator.marker = center
    }

    private func dotView() -> UIView {
        let outer = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 14))
        outer.backgroundColor = UIColor(Color.warmIvory)
        outer.layer.cornerRadius = 7
        let inner = UIView(frame: CGRect(x: 3, y: 3, width: 8, height: 8))
        inner.backgroundColor = UIColor(Color.forestGreen)
        inner.layer.cornerRadius = 4
        outer.addSubview(inner)
        return outer
    }

    private func fitCamera(_ mapView: GMSMapView, animated: Bool) {
        let bounds = GMSCoordinateBounds(
            coordinate: CLLocationCoordinate2D(latitude: city.minLat, longitude: city.minLon),
            coordinate: CLLocationCoordinate2D(latitude: city.maxLat, longitude: city.maxLon)
        )
        let update = GMSCameraUpdate.fit(bounds, withPadding: 28)
        if animated {
            mapView.animate(with: update)
        } else {
            mapView.moveCamera(update)
        }
    }
}

// MARK: - Card wrapper (label + coordinates, same chrome as before)

struct VerifiedShadeCoveragePreview: View {
    let city: VerifiedShadeCity
    // Defaults match the adaptive labelPrimary/labelSecondary tokens used
    // when this sits on a normal (adaptive) surface, e.g. Settings. Callers
    // placing this on a fixed-color background (e.g. onboarding's dark green)
    // must override these — labelPrimary in light mode is nearly identical to
    // brightMapsForest, so the default is invisible there.
    var titleColor: Color = .labelPrimary
    var detailColor: Color = .labelTertiary
    var coordinateColor: Color = .labelSecondary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.forestGreen)
                Text("\(city.name) verified shade coverage")
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(titleColor)
                Spacer(minLength: 8)
                Text("\(city.lonSpan, specifier: "%.1f") x \(city.latSpan, specifier: "%.1f") deg")
                    .font(.brightNano)
                    .foregroundStyle(detailColor)
            }

            CityBBoxMapPreview(city: city)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.forestGreen.opacity(0.14), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    Text("Verified ingest area")
                        .font(.brightNano.weight(.semibold))
                        .foregroundStyle(Color.forestGreen.opacity(0.9))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.warmIvory.opacity(0.86), in: Capsule())
                        .padding(10)
                }

            HStack(spacing: 10) {
                Label("SW \(city.minLat, specifier: "%.1f"), \(city.minLon, specifier: "%.1f")", systemImage: "arrow.down.left")
                Spacer(minLength: 6)
                Label("NE \(city.maxLat, specifier: "%.1f"), \(city.maxLon, specifier: "%.1f")", systemImage: "arrow.up.right")
            }
            .font(.brightNano)
            .foregroundStyle(coordinateColor)
            .minimumScaleFactor(0.72)
        }
        .padding(.vertical, 4)
    }
}
