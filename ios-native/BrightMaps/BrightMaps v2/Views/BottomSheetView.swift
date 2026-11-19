import SwiftUI

// MARK: - BottomSheetView
struct BottomSheetView<Content: View>: View {
    @ViewBuilder var content: () -> Content
    /// When set, the sheet snaps to this detent. Drag still works after snap.
    var requestedDetent: SheetDetent? = nil
    var backgroundColor: Color = .sheetBackground
    var usesBrandGlass: Bool = false

    @State private var offsetY: CGFloat = 0
    @State private var currentDetent: SheetDetent = .collapsed

    enum SheetDetent: CaseIterable {
        case collapsed, mid, expanded
    }

    private func visibleHeight(for detent: SheetDetent, in screenHeight: CGFloat, bottomInset: CGFloat = 0) -> CGFloat {
        let safeBottom = max(bottomInset, 0)
        switch detent {
        case .collapsed: return min(screenHeight * 0.34, 236 + safeBottom)
        case .mid:       return min(screenHeight * 0.58, 420 + safeBottom)
        case .expanded:  return screenHeight * 0.90
        }
    }

    private func detentValue(_ detent: SheetDetent, in screenHeight: CGFloat, bottomInset: CGFloat = 0) -> CGFloat {
        max(0, screenHeight - visibleHeight(for: detent, in: screenHeight, bottomInset: bottomInset))
    }

    var body: some View {
        GeometryReader { geo in
            let screen = geo.size.height
            let bottomInset = geo.safeAreaInsets.bottom
            let target = detentValue(currentDetent, in: screen, bottomInset: bottomInset)
            let height = visibleHeight(for: currentDetent, in: screen, bottomInset: bottomInset)

            VStack(spacing: 0) {
                // Drag handle — only this area handles sheet dragging
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .overlay(
                        Capsule()
                            .fill(Color.labelTertiary.opacity(0.45))
                            .frame(width: 40, height: 5)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .onChanged { value in
                                let drag = value.translation.height
                                let base = detentValue(currentDetent, in: screen, bottomInset: bottomInset)
                                let newY = base + drag
                                let minY = detentValue(.expanded, in: screen, bottomInset: bottomInset)
                                let maxY = detentValue(.collapsed, in: screen, bottomInset: bottomInset)
                                offsetY = min(maxY, max(minY, newY)) - base
                            }
                            .onEnded { value in
                                let velocity = value.predictedEndTranslation.height - value.translation.height
                                snap(velocity: velocity, in: screen, bottomInset: bottomInset)
                            }
                    )

                // Content — no gesture conflict
                ScrollView(.vertical, showsIndicators: false) {
                    content()
                        .padding(.bottom, bottomInset + 72)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                sheetBackgroundShape
            }
            .clipShape(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: Radius.xl, bottomLeading: 0,
                                       bottomTrailing: 0, topTrailing: Radius.xl),
                    style: .continuous
                )
            )
            .overlay(alignment: .top) {
                // Top border highlight
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: Radius.xl, bottomLeading: 0,
                                       bottomTrailing: 0, topTrailing: Radius.xl),
                    style: .continuous
                )
                .strokeBorder(
                    Color.forestGreen.opacity(0.12),
                    lineWidth: 1
                )
            }
            .shadow(color: Color(red: 0.0, green: 0.05, blue: 0.15).opacity(0.14), radius: 16, x: 0, y: -4)
            .shadow(color: Color.black.opacity(0.07), radius: 5, x: 0, y: -1)
            .offset(y: target + offsetY)
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: currentDetent)
            .onChange(of: requestedDetent) { _, detent in
                if let detent {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                        currentDetent = detent
                        offsetY = 0
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sheetBackgroundShape: some View {
        let shape = UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: Radius.xl, bottomLeading: 0,
                               bottomTrailing: 0, topTrailing: Radius.xl),
            style: .continuous
        )

        if usesBrandGlass {
            BrandGlassPanelBackground(cornerRadius: Radius.xl)
        } else {
            shape.fill(backgroundColor)
        }
    }

    private func snap(velocity: CGFloat, in screen: CGFloat, bottomInset: CGFloat = 0) {
        let current = detentValue(currentDetent, in: screen, bottomInset: bottomInset)
        let projected = current + offsetY + velocity * 0.25

        let detents = SheetDetent.allCases
        let velocityThreshold: CGFloat = 600

        if velocity > velocityThreshold,
           let next = detents.first(where: { detentValue($0, in: screen, bottomInset: bottomInset) > current }) {
            currentDetent = next
        } else if velocity < -velocityThreshold,
                  let prev = detents.last(where: { detentValue($0, in: screen, bottomInset: bottomInset) < current }) {
            currentDetent = prev
        } else {
            // Snap to nearest
            currentDetent = detents.min(by: {
                abs(detentValue($0, in: screen, bottomInset: bottomInset) - projected) < abs(detentValue($1, in: screen, bottomInset: bottomInset) - projected)
            }) ?? currentDetent
        }
        offsetY = 0
    }
}

// MARK: - BrandGlassPanelBackground
struct BrandGlassPanelBackground: View {
    var cornerRadius: CGFloat = Radius.xl

    var body: some View {
        let shape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: cornerRadius,
                bottomLeading: 0,
                bottomTrailing: 0,
                topTrailing: cornerRadius
            ),
            style: .continuous
        )

        ZStack {
            shape.fill(Color.sheetBackground)
            shape.fill(Color.adaptive(light: "#FFFFFF", dark: "#06120C").opacity(0.72))
            shape.fill(Color.forestGreen.opacity(0.035))
        }
        .overlay {
            shape.strokeBorder(Color.forestGreen.opacity(0.12), lineWidth: 0.75)
        }
    }
}

#Preview {
    ZStack(alignment: .bottom) {
        Color.sheetBackground.ignoresSafeArea()
        BottomSheetView {
            VStack(spacing: 16) {
                ForEach(0..<5, id: \.self) { i in
                    Text("Row \(i)")
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }
            }
            .padding()
        }
    }
    .ignoresSafeArea()
}
