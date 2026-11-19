import SwiftUI

// MARK: - Map Layer Toggle View

/// Floating panel for toggling Google Maps built-in layers.
/// The collapsed button always occupies exactly 44×44 in the layout — the
/// expanded panel floats via .overlay so surrounding UI never shifts.
struct MapLayerToggleView: View {
    @EnvironmentObject var appState: AppState
    @Binding var isExpanded: Bool
    @Binding var mapViewMode: MapViewMode
    @Binding var trafficEnabled: Bool
    @Binding var transitEnabled: Bool
    @Binding var bikingEnabled: Bool
    var mapBounds: (south: Double, west: Double, north: Double, east: Double) = (33.734, -84.4105, 33.764, -84.3655)
    private let overlayColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        // Always 44×44 in the parent VStack — no layout shift when expanded
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { isExpanded.toggle() }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isExpanded ? .white : .primary)
                .frame(width: 44, height: 44)
                .background(
                    isExpanded ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.ultraThinMaterial),
                    in: Circle()
                )
                .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Map layers")
        // Expanded panel floats as an overlay — no impact on surrounding layout
        .overlay(alignment: .topTrailing) {
            expandedPanel
                .offset(x: 0, y: 52)  // button height (44) + 8pt gap
                .opacity(isExpanded ? 1 : 0)
                .scaleEffect(isExpanded ? 1 : 0.85, anchor: .topTrailing)
                .allowsHitTesting(isExpanded)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isExpanded)
    }

    // MARK: - Expanded Panel

    private var expandedPanel: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("MAP LAYERS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { withAnimation { isExpanded = false } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider().padding(.horizontal, 8)

            // Map Type
            VStack(alignment: .leading, spacing: 8) {
                Text("MAP TYPE")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    mapTypeButton(.standard,  icon: "map.fill",              label: "Default")
                    mapTypeButton(.satellite, icon: "globe.americas.fill",   label: "Satellite")
                    mapTypeButton(.terrain,   icon: "mountain.2.fill",       label: "Terrain")
                }
                .padding(.horizontal, 10)
            }
            .padding(.vertical, 10)

            Divider().padding(.horizontal, 8)

            VStack(alignment: .leading, spacing: 8) {
                Text("MODE")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    ForEach(MapMode.allCases) { mode in
                        mapModeButton(mode)
                    }
                }
                .padding(.horizontal, 10)
            }
            .padding(.vertical, 10)

            Divider().padding(.horizontal, 8)

            // Overlays
            VStack(alignment: .leading, spacing: 8) {
                Text("OVERLAYS")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                LazyVGrid(columns: overlayColumns, spacing: 8) {
                    overlayToggleTile(icon: "car.fill", label: "Traffic", isOn: $trafficEnabled, color: Color(red: 0.9, green: 0.3, blue: 0.2))
                    ForEach(MapLayerType.v1Cases) { layer in
                        appLayerToggleTile(
                            id: layer.rawValue,
                            icon: layer.icon,
                            label: layer.displayName,
                            color: layer.tint,
                            onClear: {
                                appState.mapLayerData[layer.rawValue] = nil
                                if layer == .comfort { appState.comfortCanvasData = nil }
                                if layer == .aqi { appState.layerAQIData = nil }
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
            }
            .padding(.bottom, 10)
        }
        .frame(width: 340)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 6)
    }

    private func mapTypeButton(_ mode: MapViewMode, icon: String, label: String) -> some View {
        let isSelected = mapViewMode == mode
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) { mapViewMode = mode }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : .primary.opacity(0.7))
                    .frame(width: 44, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.forestGreen : Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.1), lineWidth: 1)
                    )
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.forestGreen : .primary.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.2, dampingFraction: 0.75), value: isSelected)
    }

    private func mapModeButton(_ mode: MapMode) -> some View {
        let isSelected = appState.mapMode == mode
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                if mode == .explore && !FeatureGate.isEnabled(.wanderMode) {
                    appState.showUpgradePaywall = true
                    return
                }
                appState.mapMode = mode
            }
        } label: {
            Text(mode.displayName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isSelected ? .white : .primary.opacity(0.72))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isSelected ? Color.forestGreen : Color.primary.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
    }

    private func overlayToggleRow(icon: String, label: String, isOn: Binding<Bool>, color: Color) -> some View {
        Button {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { isOn.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? .white : color)
                    .frame(width: 26, height: 26)
                    .background(isOn.wrappedValue ? color : color.opacity(0.12), in: Circle())

                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                ZStack(alignment: isOn.wrappedValue ? .trailing : .leading) {
                    Capsule().fill(isOn.wrappedValue ? color : Color.primary.opacity(0.15))
                        .frame(width: 36, height: 20)
                    Circle().fill(.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: .black.opacity(0.15), radius: 2, x: 0, y: 1)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isOn.wrappedValue)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isOn.wrappedValue ? color.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func overlayToggleTile(icon: String, label: String, isOn: Binding<Bool>, color: Color) -> some View {
        Button {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { isOn.wrappedValue.toggle() }
        } label: {
            compactToggleContent(icon: icon, label: label, color: color, isOn: isOn.wrappedValue)
        }
        .buttonStyle(.plain)
    }

    private func appLayerToggleRow(
        id: String,
        icon: String,
        label: String,
        color: Color,
        onClear: @escaping () -> Void
    ) -> some View {
        let isOn = appState.activeMapLayers.contains(id)
        return Button {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                if isOn {
                    appState.activeMapLayers.remove(id)
                    onClear()
                } else {
                    appState.activeMapLayers.insert(id)
                    appState.fetchLayerData(layer: id, bounds: mapBounds)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn ? .white : color)
                    .frame(width: 26, height: 26)
                    .background(isOn ? color : color.opacity(0.12), in: Circle())

                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? color : Color.primary.opacity(0.15))
                        .frame(width: 36, height: 20)
                    Circle().fill(.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: .black.opacity(0.15), radius: 2, x: 0, y: 1)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isOn)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isOn ? color.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func appLayerToggleTile(
        id: String,
        icon: String,
        label: String,
        color: Color,
        onClear: @escaping () -> Void
    ) -> some View {
        let isOn = appState.activeMapLayers.contains(id)
        // Mirrors mapModeButton's existing Pro-gate pattern above (.explore
        // vs. .wanderMode): a locked layer prompts the paywall instead of
        // silently toggling on with no data, which previously left free
        // users staring at an "active" tile that never showed anything.
        let isLocked = id == MapLayerType.amenities.rawValue && !FeatureGate.isEnabled(.amenitiesInfrastructureLayer)
        return Button {
            if isLocked {
                appState.showUpgradePaywall = true
                return
            }
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                if isOn {
                    appState.activeMapLayers.remove(id)
                    onClear()
                } else {
                    appState.activeMapLayers.insert(id)
                    appState.fetchLayerData(layer: id, bounds: mapBounds)
                }
            }
        } label: {
            compactToggleContent(icon: icon, label: label, color: color, isOn: isOn, isLocked: isLocked)
        }
        .buttonStyle(.plain)
    }

    private func compactToggleContent(icon: String, label: String, color: Color, isOn: Bool, isLocked: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isOn ? .white : color)
                .frame(width: 24, height: 24)
                .background(isOn ? color : color.opacity(0.12), in: Circle())

            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.74)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.brightAmber)
            }
        }
        .frame(height: 42)
        .padding(.horizontal, 8)
        .background(isOn ? color.opacity(0.08) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isOn ? color.opacity(0.42) : Color.primary.opacity(0.07), lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Preview

#Preview("Layer Toggle View") {
    ZStack {
        Color.gray.opacity(0.2).ignoresSafeArea()
        MapLayerToggleView(
            isExpanded: .constant(true),
            mapViewMode: .constant(.standard),
            trafficEnabled: .constant(false),
            transitEnabled: .constant(true),
            bikingEnabled: .constant(false)
        )
        .environmentObject(AppState())
    }
}
