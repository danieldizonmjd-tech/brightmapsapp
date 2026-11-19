import SwiftUI

struct WidgetGridView: View {
    @Binding var gridState: WidgetGridState
    @ObservedObject var navState: LiveNavState
    @Binding var isEditMode: Bool
    @Binding var layoutPreference: WidgetGridLayoutPreference
    let layoutMode: WidgetLayoutMode
    var gridSpacing: CGFloat = 8
    let onOpenLibrary: (Int?) -> Void
    let onInteraction: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if isEditMode {
                layoutPreferencePicker
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            LazyVGrid(
                columns: gridColumns,
                spacing: 8
            ) {
                ForEach(0..<layoutPreference.visibleSlotCount, id: \.self) { index in
                    let storedWidget = gridState.slots.indices.contains(index) ? gridState.slots[index] : nil
                    let slotWidget = widgetAllowedForCurrentTier(storedWidget) ? storedWidget : nil
                    WidgetSlotView(
                        index: index,
                        widgetType: slotWidget,
                        isEditMode: isEditMode,
                        layoutPreference: layoutPreference,
                        layoutMode: effectiveWidgetLayoutMode,
                        aspectRatio: layoutPreference.aspectRatio(for: layoutMode),
                        navState: navState,
                        onRemove: { idx in
                            onInteraction()
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                gridState.remove(at: idx)
                            }
                        },
                        onDrop: { destinationIndex, droppedWidget in
                            onInteraction()
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                gridState.place(droppedWidget, at: destinationIndex)
                            }
                        },
                        onOpenLibrary: { index in
                            onInteraction()
                            onOpenLibrary(index)
                        }
                    )
                    .aspectRatio(layoutPreference.aspectRatio(for: layoutMode), contentMode: .fit)
                    .onTapGesture {
                        if slotWidget == nil && !isEditMode {
                            onOpenLibrary(index)
                        }
                    }
                }
            }

            if isEditMode && hasAvailableWidgetsForCurrentTier && hasVisibleEmptySlot {
                Button {
                    onInteraction()
                    onOpenLibrary(nil)
                } label: {
                    Label("Add Widget", systemImage: "plus.circle")
                        .font(.captionMedium)
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.white.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                                )
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private var effectiveWidgetLayoutMode: WidgetLayoutMode {
        layoutPreference.widgetLayoutMode == .landscape ? .landscape : layoutMode
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: gridSpacing),
            count: max(1, layoutPreference.columnCount)
        )
    }

    private var hasVisibleEmptySlot: Bool {
        (0..<layoutPreference.visibleSlotCount).contains { index in
            guard gridState.slots.indices.contains(index) else { return false }
            return gridState.slots[index] == nil || !widgetAllowedForCurrentTier(gridState.slots[index])
        }
    }

    private var hasAvailableWidgetsForCurrentTier: Bool {
        gridState.availableWidgets.contains { widgetAllowedForCurrentTier($0) }
    }

    private func widgetAllowedForCurrentTier(_ widget: NavWidgetType?) -> Bool {
        guard let widget else { return true }
        return FeatureGate.isEnabled(.shadeRouting) || widget != .shade
    }

    private var layoutPreferencePicker: some View {
        HStack(spacing: 6) {
            ForEach(WidgetGridLayoutPreference.allCases) { preference in
                Button {
                    onInteraction()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        layoutPreference = preference
                    }
                } label: {
                    Text(preference.label)
                        .font(Font.label)
                        .foregroundStyle(layoutPreference == preference ? Color.canopyGreen : .white.opacity(0.72))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(layoutPreference == preference ? Color.white.opacity(0.92) : Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

#Preview("Widget Grid Portrait") {
    @Previewable @State var gridState = {
        var state = WidgetGridState()
        state.place(.shade, at: 0)
        state.place(.comfortScore, at: 1)
        state.place(.elevationGrade, at: 2)
        state.place(.speedDirection, at: 3)
        return state
    }()
    @Previewable @State var editMode = false

    return WidgetGridView(
        gridState: $gridState,
        navState: .preview,
        isEditMode: $editMode,
        layoutPreference: .constant(.fourNarrow),
        layoutMode: .portrait,
        onOpenLibrary: { _ in },
        onInteraction: {}
    )
    .padding()
    .background(Color.navStripBackground)
}

#Preview("Widget Grid Landscape") {
    @Previewable @State var gridState = {
        var state = WidgetGridState()
        state.place(.shade, at: 0)
        state.place(.comfortScore, at: 1)
        state.place(.elevationGrade, at: 2)
        state.place(.speedDirection, at: 3)
        return state
    }()
    @Previewable @State var editMode = false

    return WidgetGridView(
        gridState: $gridState,
        navState: .preview,
        isEditMode: $editMode,
        layoutPreference: .constant(.twoWide),
        layoutMode: .landscape,
        onOpenLibrary: { _ in },
        onInteraction: {}
    )
    .frame(width: 320, height: 320)
    .padding()
    .background(Color.navStripBackground)
}
