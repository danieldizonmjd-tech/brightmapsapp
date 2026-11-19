import SwiftUI

// MARK: - Map Layer Types
enum MapLayerType: String, CaseIterable, Identifiable, Equatable {
    case shade     = "shade"
    case comfort   = "comfort"
    case heatIsland = "heat-island"
    case aqi       = "aqi"
    case pollen    = "pollen"
    case trails    = "trails"
    case noise     = "noise"
    case surface   = "surface"
    case restStops = "rest-stops"
    case safety    = "safety"
    case bike      = "bike"
    case transit   = "transit"
    case traffic   = "traffic"
    case satellite = "satellite"
    case terrain   = "terrain"
    case amenities = "amenities"

    var id: String { rawValue }

    static let v1Cases: [MapLayerType] = [.amenities]

    var isV1Layer: Bool {
        Self.v1Cases.contains(self)
    }

    var displayName: String {
        switch self {
        case .shade:     return "Shade"
        case .comfort:   return "Comfort"
        case .heatIsland:return "Heat"
        case .aqi:       return "Air"
        case .pollen:    return "Pollen"
        case .trails:    return "Trails"
        case .noise:     return "Noise"
        case .surface:   return "Surface"
        case .restStops: return "Rest"
        case .safety:    return "Safety"
        case .bike:      return "Bike"
        case .transit:   return "Transit"
        case .traffic:   return "Traffic"
        case .satellite: return "Satellite"
        case .terrain:   return "Terrain"
        case .amenities: return "Amenities"
        }
    }

    var icon: String {
        switch self {
        case .shade:     return "sun.max.fill"
        case .comfort:   return "heart.fill"
        case .heatIsland:return "thermometer.sun.fill"
        case .aqi:       return "wind"
        case .pollen:    return "camera.macro"
        case .trails:    return "figure.walk"
        case .noise:     return "speaker.wave.2.fill"
        case .surface:   return "road.lanes"
        case .restStops: return "cup.and.saucer.fill"
        case .safety:    return "shield.fill"
        case .bike:      return "bicycle"
        case .transit:   return "tram.fill"
        case .traffic:   return "car.fill"
        case .satellite: return "globe.americas.fill"
        case .terrain:   return "mountain.2.fill"
        case .amenities: return "bicycle"
        }
    }

    var color: Color {
        switch self {
        case .shade:     return .forestGreen
        case .comfort:   return .forestGreen
        case .heatIsland:return .uvOrange
        case .aqi:       return .skyBlue
        case .pollen:    return .sageGreen
        case .trails:    return .forestGreen
        case .noise:     return .brightAmber
        case .surface:   return .labelSecondary
        case .restStops: return .rainBlue
        case .safety:    return .safeGreen
        case .bike:      return .forestGreen
        case .transit:   return .sageGreen
        case .traffic:   return .brightAmber
        case .satellite: return .forestGreen
        case .terrain:   return .terrainGreen
        case .amenities: return .brightAmber
        }
    }

    var tint: Color { color }
}

// MARK: - MapLayerToggleBar
struct MapLayerToggleBar: View {
    @EnvironmentObject var appState: AppState
    var mapBounds: (south: Double, west: Double, north: Double, east: Double)

    private let overlayLayers: [MapLayerType] = [.safety, .bike, .transit]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(overlayLayers) { layer in
                let active = appState.activeMapLayers.contains(layer.rawValue)
                Button {
                    toggleLayer(layer)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: layer.icon)
                            .font(.brightSmall.weight(.semibold))
                        Text(layer.displayName)
                            .font(.brightMicro)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(active ? .white : layer.color)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(active ? layer.color : layer.color.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(layer.color.opacity(active ? 0 : 0.3), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: active)
            }
        }
    }

    private func toggleLayer(_ layer: MapLayerType) {
        let key = layer.rawValue
        if appState.activeMapLayers.contains(key) {
            appState.activeMapLayers.remove(key)
        } else {
            appState.activeMapLayers.insert(key)
            appState.fetchLayerData(layer: key, bounds: mapBounds)
        }
    }
}

// MARK: - MapLayerButton
struct MapLayerButton: View {
    @EnvironmentObject var appState: AppState
    var mapBounds: (south: Double, west: Double, north: Double, east: Double)
    @State private var showPanel = false

    private let overlayLayers: [MapLayerType] = [.safety, .bike, .transit, .traffic]
    private let gridColumns = [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)]

    var body: some View {
        // Icon-only toggle button — panel rendered as overlay so it never affects HStack layout
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                showPanel.toggle()
            }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(showPanel ? .white : Color.primary)
                .frame(width: IconSize.button, height: IconSize.button)
                .background(showPanel ? Color.accentColor : Color(UIColor.secondarySystemBackground), in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showPanel ? "Close map layers" : "Map layers")
        .overlay(alignment: .topTrailing) {
            if showPanel {
                layerPanel
                    .offset(y: 48)
                    .fixedSize()
                    .transition(.scale(scale: 0.88, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .zIndex(50)
    }

    private var layerPanel: some View {
        VStack(alignment: .leading, spacing: 14) {

            // ── OVERLAYS 3×2 grid ──────────────────────────────────
            VStack(alignment: .leading, spacing: 8) {
                Text("OVERLAYS")
                    .font(.brightTiny.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(Color.labelSecondary)

                LazyVGrid(columns: gridColumns, spacing: 8) {
                    ForEach(overlayLayers) { layer in
                        overlayGridCell(layer)
                    }
                    // 6th placeholder cell so grid is always 3×2
                    Color.clear.frame(height: 62)
                }
            }

            Divider()
                .padding(.horizontal, -2)

            // ── MAP TYPE 3-button row ──────────────────────────────
            VStack(alignment: .leading, spacing: 8) {
                Text("MAP TYPE")
                    .font(.brightTiny.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(Color.labelSecondary)

                HStack(spacing: 6) {
                    mapTypeCell(label: "Standard",  icon: "map.fill",            mode: .standard)
                    mapTypeCell(label: "Hybrid",    icon: "globe.americas.fill",  mode: .satellite)
                    mapTypeCell(label: "Terrain",   icon: "mountain.2.fill",      mode: .terrain)
                }
            }
        }
        .padding(Spacing.md)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(Color.labelPrimary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 6)
        .frame(width: 230)
    }

    // MARK: - Overlay grid cell (toggleable, color-fills when on)
    @ViewBuilder
    private func overlayGridCell(_ layer: MapLayerType) -> some View {
        let isOn = layer == .traffic
            ? appState.trafficEnabled
            : appState.activeMapLayers.contains(layer.rawValue)

        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                if layer == .traffic {
                    appState.trafficEnabled.toggle()
                } else {
                    let key = layer.rawValue
                    if appState.activeMapLayers.contains(key) {
                        appState.activeMapLayers.remove(key)
                    } else {
                        appState.activeMapLayers.insert(key)
                        appState.fetchLayerData(layer: key, bounds: mapBounds)
                    }
                }
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: layer.icon)
                    .font(.brightSubhead.weight(.semibold))
                    .foregroundStyle(isOn ? .white : layer.color)
                Text(layer.displayName)
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(isOn ? Color.white.opacity(0.92) : Color.labelPrimary.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isOn ? layer.color : layer.color.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(layer.color.opacity(isOn ? 0 : 0.22), lineWidth: 1)
                    )
            )
            .shadow(color: isOn ? layer.color.opacity(0.4) : .clear, radius: 6, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isOn)
        .accessibilityLabel("\(layer.displayName) layer, \(isOn ? "on" : "off")")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Map type cell (radio select, accent when selected)
    @ViewBuilder
    private func mapTypeCell(label: String, icon: String, mode: MapViewMode) -> some View {
        let isSelected = appState.mapViewMode == mode

        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                appState.mapViewMode = mode
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.brightSubhead.weight(.semibold))
                    .foregroundStyle(isSelected ? .white : Color.labelSecondary)
                Text(label)
                    .font(.brightTiny.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.labelPrimary.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.12), lineWidth: 1)
                    )
            )
            .shadow(color: isSelected ? Color.accentColor.opacity(0.4) : .clear, radius: 6, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isSelected)
        .accessibilityLabel("\(label) map type\(isSelected ? ", selected" : "")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
