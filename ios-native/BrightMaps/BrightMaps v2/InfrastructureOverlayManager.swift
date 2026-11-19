import CoreLocation
import MapKit
import Observation

@Observable
@MainActor
final class InfrastructureOverlayManager {
    var bikeLayerEnabled: Bool = false {
        didSet { if !bikeLayerEnabled { clearLayer(.bike) } }
    }
    var pedestrianLayerEnabled: Bool = false {
        didSet { if !pedestrianLayerEnabled { clearLayer(.pedestrian) } }
    }
    var comfortLayerEnabled: Bool = false {
        didSet { if !comfortLayerEnabled { clearLayer(.comfort) } }
    }

    private(set) var bikeAnnotations: [InfrastructureAnnotation] = []
    private(set) var bikeOverlays: [MKPolyline] = []
    private(set) var pedestrianAnnotations: [InfrastructureAnnotation] = []
    private(set) var pedestrianOverlays: [MKPolyline] = []
    private(set) var comfortAnnotations: [InfrastructureAnnotation] = []

    enum Layer { case bike, pedestrian, comfort }

    func canEnable(_ layer: Layer) -> Bool {
        switch layer {
        case .bike: return FeatureGate.isEnabled(.bikeInfrastructureLayer)
        case .pedestrian: return FeatureGate.isEnabled(.pedestrianInfrastructureLayer)
        case .comfort: return FeatureGate.isEnabled(.comfortInfrastructureLayer)
        }
    }

    func load(layer: Layer, bounds: MapBounds) async {
        guard canEnable(layer) else { return }
        do {
            let collection = try await BrightMapsAPI.fetchInfrastructure(layer: layer.apiPath, bounds: bounds)
            apply(collection: collection, to: layer)
        } catch {
            clearLayer(layer)
        }
    }

    private func apply(collection: InfrastructureFeatureCollection, to layer: Layer) {
        var annotations: [InfrastructureAnnotation] = []
        var overlays: [MKPolyline] = []
        for feature in collection.features {
            switch feature.geometry {
            case .point(let coordinate):
                annotations.append(InfrastructureAnnotation(
                    id: feature.id,
                    coordinate: coordinate,
                    type: feature.properties["infra_type"] ?? feature.properties["type"] ?? "infrastructure",
                    tags: feature.properties,
                    layer: layer
                ))
            case .line(let coordinates):
                guard coordinates.count >= 2 else { continue }
                overlays.append(MKPolyline(coordinates: coordinates, count: coordinates.count))
            }
        }

        switch layer {
        case .bike:
            bikeAnnotations = annotations
            bikeOverlays = overlays
        case .pedestrian:
            pedestrianAnnotations = annotations
            pedestrianOverlays = overlays
        case .comfort:
            comfortAnnotations = annotations
        }
    }

    private func clearLayer(_ layer: Layer) {
        switch layer {
        case .bike:
            bikeAnnotations = []
            bikeOverlays = []
        case .pedestrian:
            pedestrianAnnotations = []
            pedestrianOverlays = []
        case .comfort:
            comfortAnnotations = []
        }
    }
}

extension InfrastructureOverlayManager.Layer {
    var apiPath: String {
        switch self {
        case .bike: return "bike"
        case .pedestrian: return "pedestrian"
        case .comfort: return "comfort"
        }
    }
}

struct InfrastructureAnnotation: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let type: String
    let tags: [String: String]
    let layer: InfrastructureOverlayManager.Layer
}

struct InfrastructureFeatureCollection {
    let features: [InfrastructureFeature]
}

struct InfrastructureFeature {
    enum Geometry {
        case point(CLLocationCoordinate2D)
        case line([CLLocationCoordinate2D])
    }

    let id: String
    let geometry: Geometry
    let properties: [String: String]
}
