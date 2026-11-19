import SwiftUI

// MARK: - DepartureSlot
struct DepartureSlot: Identifiable {
    let id = UUID()
    var label: String
    var offset: TimeInterval     // seconds from now
    var shadeScore: Float        // 0–1 predicted shade for departure time
    var isBestWindow: Bool
}

// MARK: - ShadeForecastStrip
/// Horizontally scrolling strip of departure time windows with per-slot shade scores.
/// Selecting a slot triggers a crossfade route update.
struct ShadeForecastStrip: View {

    @EnvironmentObject var appState: AppState
    @State private var selectedSlotID: UUID?
    @State private var appeared = false

    private let slots: [DepartureSlot]

    init(currentShade: Double = 0.5) {
        // Generate departure slots: now, +30min, +1hr, +90min, +2hr, +3hr
        let offsets: [(String, TimeInterval)] = [
            ("Leave now",   0),
            ("+30 min",     1800),
            ("+1 hr",       3600),
            ("+90 min",     5400),
            ("+2 hrs",      7200),
            ("+3 hrs",      10800),
        ]
        // Shade shifts throughout the day based on a sinusoidal sun path approximation
        let hour = Double(Calendar.current.component(.hour, from: Date()))
        var builtSlots: [DepartureSlot] = []
        for (label, offset) in offsets {
            let h = hour + offset / 3600
            // Peak shade (sun highest) around 14h (2pm); best shade before 9 or after 18
            let raw = 0.4 + 0.45 * (1 - abs(sin((h - 6) * .pi / 12)))
            builtSlots.append(DepartureSlot(
                label: label,
                offset: offset,
                shadeScore: Float(max(0.1, min(1.0, raw))),
                isBestWindow: false
            ))
        }
        // Mark best window
        if let bestIdx = builtSlots.indices.max(by: { builtSlots[$0].shadeScore < builtSlots[$1].shadeScore }) {
            builtSlots[bestIdx] = DepartureSlot(
                label: builtSlots[bestIdx].label,
                offset: builtSlots[bestIdx].offset,
                shadeScore: builtSlots[bestIdx].shadeScore,
                isBestWindow: true
            )
        }
        self.slots = builtSlots
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerLabel

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { i, slot in
                        SlotCard(
                            slot: slot,
                            isSelected: selectedSlotID == slot.id,
                            revealDelay: Double(i) * BrightMapsTheme.Anim.staggerStep
                        )
                        .onTapGesture { selectSlot(slot) }
                    }
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 4)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        .onAppear { appeared = true }
    }

    // MARK: - Header

    private var headerLabel: some View {
        HStack {
            Label("Best Time to Walk", systemImage: "sun.horizon.fill")
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
            Spacer()
            if let sel = slots.first(where: { $0.id == selectedSlotID }) {
                Text(sel.label)
                    .font(.brightMicro)
                    .foregroundStyle(Color.brightAmber)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Selection action

    private func selectSlot(_ slot: DepartureSlot) {
        withAnimation(BrightMapsTheme.Anim.snap) {
            selectedSlotID = slot.id
        }
        // Update departure date in AppState
        let newDate = slot.offset == 0 ? nil : Date().addingTimeInterval(slot.offset)
        withAnimation(BrightMapsTheme.Anim.spring) {
            appState.departureDate = newDate
        }
        // Re-fetch routes with the new departure time
        if let dest = appState.selectedDestination {
            Task {
                await appState.fetchRoutes(to: dest.coordinate)
            }
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

// MARK: - SlotCard
private struct SlotCard: View {

    let slot: DepartureSlot
    let isSelected: Bool
    let revealDelay: Double

    @State private var appeared = false

    private var barHeight: CGFloat { 28 + 28 * CGFloat(slot.shadeScore) }
    private var scoreColor: Color   { Color.scoreColor(for: slot.shadeScore) }

    var body: some View {
        VStack(spacing: 6) {
            // Micro shade heatmap bar
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.labelTertiary.opacity(0.1))
                    Capsule().fill(scoreColor.opacity(0.75))
                        .frame(height: appeared ? barHeight : 4)
                }
            }
            .frame(width: 6, height: 56)
            .animation(BrightMapsTheme.Anim.reveal.delay(revealDelay), value: appeared)

            Text("\(Int((slot.shadeScore * 100).rounded()))%")
                .font(.brightNano.weight(.bold))
                .foregroundStyle(isSelected ? scoreColor : Color.labelSecondary)
                .monospacedDigit()
                .contentTransition(.numericText())

            Text(slot.label)
                .font(.brightNano)
                .foregroundStyle(Color.labelTertiary)
                .multilineTextAlignment(.center)
                .frame(width: 54)
        }
        .frame(width: 64)
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .background {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(isSelected ? scoreColor.opacity(0.12) : Color.cardBackground.opacity(0.6))
            if slot.isBestWindow {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(scoreColor.opacity(isSelected ? 0.7 : 0.3), lineWidth: 1.5)
            }
        }
        .if(slot.isBestWindow && !isSelected) { view in
            view.overlay(alignment: .top) {
                Text("BEST")
                    .font(.brightNano.weight(.bold))
                    .foregroundStyle(scoreColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(scoreColor.opacity(0.15), in: Capsule())
                    .offset(y: -8)
            }
        }
        .scaleEffect(isSelected ? 1.04 : 1.0)
        .animation(BrightMapsTheme.Anim.snap, value: isSelected)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 12)
        .animation(BrightMapsTheme.Anim.reveal.delay(revealDelay), value: appeared)
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(slot.label), \(Int((slot.shadeScore * 100).rounded()))% shade\(slot.isBestWindow ? ", best window" : "")")
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.sheetBackground.ignoresSafeArea()
        ShadeForecastStrip()
            .padding(.vertical, Spacing.sm)
            .background(Color.cardBackground)
    }
    .environmentObject(AppState())
}
