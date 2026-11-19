import SwiftUI

// DESIGN NOTE: The unification spec calls for "Free" / "Pro" section groups with
// per-row Pro pills and paywall taps. This panel currently has no per-layer tier
// data (`LayerDefinition` has no tier field) and no FeatureGate wiring — adding
// that requires a model change, out of scope for this pass.

// MARK: - LayerDefinition
private struct LayerDefinition: Identifiable {
    let id: String
    let label: String
    let icon: String
    let tint: Color
    let isAvailable: Bool
    let badge: String?   // nil = no badge; "NEW" / "BETA" / "SOON"
}

// MARK: - LayerTogglePanel
/// Bottom sheet panel for toggling map overlay layers.
/// Uses presentationDetents for compact / expanded sizing.
struct LayerTogglePanel: View {

    @EnvironmentObject var appState: AppState
    @Binding var isPresented: Bool
    @State private var isRecalculating = false

    private let layers: [LayerDefinition] = [
        .init(id: BrightMapsTheme.LayerID.aqi,     label: "Air Quality",   icon: "wind",                 tint: .skyBlue,       isAvailable: true,  badge: nil),
        .init(id: BrightMapsTheme.LayerID.crime,   label: "Safety Zones",  icon: "shield.fill",          tint: .safeGreen,     isAvailable: true,  badge: nil),
        .init(id: BrightMapsTheme.LayerID.bike,    label: "Bike Lanes",    icon: "bicycle",              tint: .sageGreen,     isAvailable: true,  badge: nil),
        .init(id: BrightMapsTheme.LayerID.weather, label: "Weather",       icon: "cloud.sun.fill",       tint: .rainBlue,      isAvailable: true,  badge: "BETA"),
        .init(id: "noise",                          label: "Noise Map",     icon: "speaker.wave.3.fill",  tint: .warningAmber,  isAvailable: false, badge: "SOON"),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                dragHandle

                Text("Tap a layer to toggle it on or off")
                    .font(.brightCaption)
                    .foregroundStyle(Color.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.md)
                    .padding(.top, Spacing.xs)

                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: Spacing.sm),
                            GridItem(.flexible(), spacing: Spacing.sm)
                        ],
                        spacing: Spacing.sm
                    ) {
                        ForEach(Array(layers.enumerated()), id: \.element.id) { i, layer in
                            LayerTile(
                                layer: layer,
                                isOn: appState.activeMapLayers.contains(layer.id),
                                revealDelay: Double(i) * BrightMapsTheme.Anim.staggerStep
                            ) { newValue in
                                toggleLayer(layer.id, on: newValue)
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.md)
                    .padding(.top, Spacing.sm)
                    .padding(.bottom, Spacing.xl)
                }

                // Composite score recalculate row
                if !appState.activeMapLayers.isEmpty {
                    recalculateRow
                        .padding(.horizontal, Spacing.md)
                        .padding(.bottom, Spacing.md)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle("Map Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { isPresented = false }
                        .font(.brightBody.weight(.semibold))
                        .foregroundStyle(Color.forestGreenLight)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)  // we draw our own
        .presentationBackground(.regularMaterial)
    }

    // MARK: - Drag Handle

    private var dragHandle: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color.divider)
            .frame(width: 36, height: 4)  // fixed-dimension drag indicator
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xs)
    }

    // MARK: - Recalculate Row

    private var recalculateRow: some View {
        Button {
            recalculateCompositeScore()
        } label: {
            HStack(spacing: 10) {
                if isRecalculating {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.brightCaption.weight(.semibold))
                }
                Text(isRecalculating ? "Recalculating comfort" : "Recalculate Comfort Score")
                    .font(.buttonPrimary)
            }
            .foregroundStyle(Color.textInverse)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .background(
                isRecalculating
                    ? Color.forestGreenLight.opacity(0.6)
                    : Color.forestGreenLight,
                in: RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
            )
        }
        .disabled(isRecalculating)
        .animation(BrightMapsTheme.Anim.spring, value: isRecalculating)
    }

    // MARK: - Actions

    private func toggleLayer(_ id: String, on: Bool) {
        withAnimation(BrightMapsTheme.Anim.spring) {
            if on {
                appState.activeMapLayers.insert(id)
            } else {
                appState.activeMapLayers.remove(id)
            }
        }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func recalculateCompositeScore() {
        guard let dest = appState.selectedDestination else { return }
        isRecalculating = true
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        Task {
            await appState.fetchRoutes(to: dest.coordinate)
            withAnimation(BrightMapsTheme.Anim.spring) {
                isRecalculating = false
            }
        }
    }
}

// MARK: - LayerRow
private struct LayerRow: View {

    let layer: LayerDefinition
    let isOn: Bool
    let revealDelay: Double
    let onChange: (Bool) -> Void

    @State private var appeared = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            // Icon
            ZStack {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(layer.isAvailable ? layer.tint.opacity(0.15) : Color.labelTertiary.opacity(0.08))
                    .frame(width: 34, height: 34)
                Image(systemName: layer.icon)
                    .font(.brightSmall.weight(.semibold))
                    .foregroundStyle(layer.isAvailable ? layer.tint : Color.labelTertiary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(layer.label)
                    .font(.brightSmall.weight(.semibold))
                    .foregroundStyle(layer.isAvailable ? Color.textPrimary : Color.labelTertiary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)

                if let badge = layer.badge {
                    Text(badge)
                        .font(.brightNano.weight(.bold))
                        .tracking(0.5)
                        .foregroundStyle(badgeColor(badge))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(badgeColor(badge).opacity(0.15), in: Capsule())
                        .if(!layer.isAvailable) { v in v.shimmer() }
                }
            }

            Spacer()

            // Toggle
            if layer.isAvailable {
                Toggle("", isOn: Binding(
                    get: { isOn },
                    set: { onChange($0) }
                ))
                .tint(layer.tint)
                .labelsHidden()
                .scaleEffect(0.78)
            } else {
                Image(systemName: "lock.fill")
                    .font(.brightTiny)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 9)
        .frame(minHeight: 62)
        .background(
            isOn ? layer.tint.opacity(0.05) : Color.clear,
            in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        )
        .opacity(appeared ? 1 : 0)
        .offset(x: appeared ? 0 : -12)
        .animation(BrightMapsTheme.Anim.reveal.delay(revealDelay), value: appeared)
        .onAppear { withAnimation { appeared = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(layer.label)\(layer.badge != nil ? ", \(layer.badge!)" : "")")
        .accessibilityValue(layer.isAvailable ? (isOn ? "on" : "off") : "unavailable")
    }

    private func badgeColor(_ badge: String) -> Color {
        switch badge {
        case "NEW":  return .safeGreen
        case "BETA": return .skyBlue
        default:     return .labelTertiary
        }
    }
}

// MARK: - Preview
#Preview {
    Color.sheetBackground.ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            LayerTogglePanel(isPresented: .constant(true))
                .environmentObject(AppState())
        }
}

private typealias LayerTile = LayerRow
