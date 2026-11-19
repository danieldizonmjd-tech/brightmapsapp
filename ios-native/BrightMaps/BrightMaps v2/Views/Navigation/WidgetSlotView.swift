import SwiftUI
import UIKit

struct WidgetSlotView: View {
    let index: Int
    let widgetType: NavWidgetType?
    let isEditMode: Bool
    let layoutPreference: WidgetGridLayoutPreference
    let layoutMode: WidgetLayoutMode
    let aspectRatio: CGFloat
    @ObservedObject var navState: LiveNavState
    let onRemove: (Int) -> Void
    let onDrop: (Int, NavWidgetType) -> Void
    let onOpenLibrary: (Int) -> Void

    @State private var isTargeted = false
    @State private var wiggleAngle: Double = 0
    @State private var wiggleTimer: Timer?
    @State private var isLongPressing = false

    var body: some View {
        Group {
            if let widgetType {
                filledSlot(widgetType)
            } else {
                emptySlot
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .dropDestination(for: NavWidgetType.self) { items, _ in
            guard let droppedWidget = items.first else { return false }
            guard !droppedWidget.isPremium || FeatureGate.comfortWidgets else {
                NotificationCenter.default.post(name: .brightMapsShowPaywall, object: nil)
                return false
            }
            guard droppedWidget.isAvailable(in: navState) else { return false }
            onDrop(index, droppedWidget)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .onChange(of: isEditMode) { _, editMode in
            configureWiggle(editMode)
        }
        .onAppear {
            configureWiggle(isEditMode)
        }
        .onDisappear {
            wiggleTimer?.invalidate()
            wiggleTimer = nil
        }
    }

    @ViewBuilder
    private func filledSlot(_ widgetType: NavWidgetType) -> some View {
        let isLocked = widgetType.isPremium && !FeatureGate.comfortWidgets
        let card = WidgetContainer(
            widgetType: widgetType,
            isEditMode: isEditMode,
            layoutMode: layoutMode,
            onRemove: { onRemove(index) }
        ) {
            if isLocked {
                LockedWidgetContent(widgetType: widgetType, layoutMode: layoutMode) {
                    NotificationCenter.default.post(name: .brightMapsShowPaywall, object: nil)
                }
            } else if !widgetType.isAvailable(in: navState) {
                UnavailableWidgetContent(widgetType: widgetType, layoutMode: layoutMode)
            } else {
                widgetView(for: widgetType)
            }
        }
        .scaleEffect(isLongPressing ? 0.95 : (isEditMode ? 0.97 : 1.0))
        .rotationEffect(isEditMode ? .degrees(wiggleAngle) : .zero)
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.forestGreenLight, lineWidth: 2)
                    .shadow(color: Color.forestGreenLight.opacity(0.80), radius: 10)
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isEditMode)
        .animation(.spring(duration: 0.1), value: isLongPressing)
        .animation(.easeInOut(duration: 0.18), value: isTargeted)
        .onLongPressGesture(minimumDuration: 0.45) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            isLongPressing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                isLongPressing = false
                onOpenLibrary(index)
            }
        }

        if isEditMode {
            card.draggable(widgetType) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(widgetType.navWidgetBackgroundColor)
                    .frame(width: 92, height: 92)
                    .overlay(
                        Image(systemName: widgetType.systemIconName)
                            .font(.navWidgetValue(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                    )
            }
        } else {
            card
        }
    }

    private var emptySlot: some View {
        RoundedRectangle(cornerRadius: layoutMode == .landscape ? 20 : 16, style: .continuous)
            .strokeBorder(
                Color.white.opacity(isTargeted ? 0.55 : 0.24),
                style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
            )
            .background(
                RoundedRectangle(cornerRadius: layoutMode == .landscape ? 20 : 16, style: .continuous)
                    .fill(isTargeted ? Color.white.opacity(0.10) : Color.black.opacity(0.10))
            )
            .overlay(
                Image(systemName: "plus")
                    .font(.navWidgetValue(size: 20, weight: .light))
                    .foregroundStyle(.white.opacity(isTargeted ? 0.60 : 0.34))
            )
            .animation(.easeInOut(duration: 0.18), value: isTargeted)
            .accessibilityLabel("Empty widget slot")
    }

    @ViewBuilder
    private func widgetView(for type: NavWidgetType) -> some View {
        switch type {
        case .elevationGrade, .shade, .speedDirection, .weather, .calories,
             .comfortScore, .hydration, .greenCanopy, .airQuality,
             .transitPulse, .sunAngle, .safetyScore, .bikeSpeed, .rideDistance:
            NavWidgetSpecCard(
                widgetType: type,
                navState: navState,
                layoutPreference: layoutPreference
            )
        }
    }

    private func configureWiggle(_ editMode: Bool) {
        wiggleTimer?.invalidate()
        wiggleTimer = nil
        guard editMode else {
            withAnimation(.easeOut(duration: 0.12)) { wiggleAngle = 0 }
            return
        }

        let delay = Double.random(in: 0..<0.25)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard isEditMode else { return }
            wiggleAngle = 1.2
            wiggleTimer = Timer.scheduledTimer(withTimeInterval: 0.50, repeats: true) { _ in
                withAnimation(.easeInOut(duration: 0.12)) {
                    wiggleAngle = wiggleAngle > 0 ? -1.2 : 1.2
                }
            }
        }
    }
}

private struct UnavailableWidgetContent: View {
    let widgetType: NavWidgetType
    let layoutMode: WidgetLayoutMode

    var body: some View {
        VStack(alignment: .leading, spacing: layoutMode == .landscape ? 8 : 6) {
            Image(systemName: widgetType.systemIconName)
                .font(.navWidgetValue(size: layoutMode == .landscape ? 18 : 16, weight: .black))
                .foregroundStyle(Color.white.opacity(0.58))

            Spacer(minLength: 0)

            Text(widgetType.displayName)
                .font(.navWidgetValue(size: layoutMode == .landscape ? 15 : 13, weight: .black))
                .foregroundStyle(.white.opacity(0.80))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)

            Text("Unavailable")
                .font(.navWidgetLabel(size: layoutMode == .landscape ? 11 : 10))
                .foregroundStyle(.white.opacity(0.56))
                .textCase(.uppercase)
                .tracking(0.8)
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
        }
        .padding(layoutMode == .landscape ? 14 : 12)
    }
}

private struct LockedWidgetContent: View {
    let widgetType: NavWidgetType
    let layoutMode: WidgetLayoutMode
    let onUpgrade: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: layoutMode == .landscape ? 8 : 6) {
            HStack {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: layoutMode == .landscape ? 34 : 30, height: layoutMode == .landscape ? 34 : 30)
                    Image(systemName: widgetType.systemIconName)
                        .font(.navWidgetValue(size: layoutMode == .landscape ? 16 : 14, weight: .black))
                }

                Spacer()

                Image(systemName: "lock.fill")
                    .font(.navWidgetValue(size: layoutMode == .landscape ? 14 : 12, weight: .black))
                    .foregroundStyle(Color.proAccent)
            }

            Spacer(minLength: 0)

            Text(widgetType.displayName)
                .font(.navWidgetValue(size: layoutMode == .landscape ? 15 : 13, weight: .black))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)

            Text("Pro widget")
                .font(.navWidgetLabel(size: layoutMode == .landscape ? 11 : 10))
                .foregroundStyle(.white.opacity(0.72))
                .textCase(.uppercase)
                .tracking(0.8)

            Button(action: onUpgrade) {
                Text("Upgrade")
                    .font(.navWidgetValue(size: 11, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.proAccent)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Upgrade to unlock \(widgetType.displayName)")
        }
        .padding(layoutMode == .landscape ? 14 : 12)
    }
}
