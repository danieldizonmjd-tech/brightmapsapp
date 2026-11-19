import SwiftUI

// MARK: - BottomSheetView
struct BottomSheetView<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @State private var offsetY: CGFloat = 0
    @State private var currentDetent: SheetDetent = .mid

    enum SheetDetent: CaseIterable {
        case collapsed, mid, expanded
    }

    private func detentValue(_ detent: SheetDetent, in screenHeight: CGFloat) -> CGFloat {
        switch detent {
        case .collapsed: return screenHeight - 160
        case .mid:       return screenHeight * 0.52
        case .expanded:  return screenHeight * 0.12
        }
    }

    var body: some View {
        GeometryReader { geo in
            let screen = geo.size.height
            let target = detentValue(currentDetent, in: screen)

            VStack(spacing: 0) {
                // Drag handle
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color(UIColor.separator))
                    .frame(width: 36, height: 4)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                // Content
                Group {
                    if currentDetent == .expanded {
                        ScrollView {
                            content()
                        }
                    } else {
                        content()
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            .frame(height: screen - target + 40)
            .background(.ultraThinMaterial)
            .background(Color.sheetBackground.opacity(0.85))
            .clipShape(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: Radius.xl, bottomLeading: 0,
                                       bottomTrailing: 0, topTrailing: Radius.xl),
                    style: .continuous
                )
            )
            .shadow(color: ShadowToken.sheet.color, radius: ShadowToken.sheet.radius,
                    x: ShadowToken.sheet.x, y: ShadowToken.sheet.y)
            .offset(y: target + offsetY)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { value in
                        let drag = value.translation.height
                        let base = detentValue(currentDetent, in: screen)
                        let newY = base + drag
                        let minY = detentValue(.expanded, in: screen)
                        let maxY = detentValue(.collapsed, in: screen)
                        offsetY = min(maxY, max(minY, newY)) - base
                    }
                    .onEnded { value in
                        let velocity = value.predictedEndTranslation.height - value.translation.height
                        snap(velocity: velocity, in: screen)
                    }
            )
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: currentDetent)
            .animation(.interactiveSpring(), value: offsetY)
        }
    }

    private func snap(velocity: CGFloat, in screen: CGFloat) {
        let current = detentValue(currentDetent, in: screen)
        let projected = current + offsetY + velocity * 0.25

        let detents = SheetDetent.allCases
        let velocityThreshold: CGFloat = 600

        if velocity > velocityThreshold,
           let next = detents.first(where: { detentValue($0, in: screen) > current }) {
            currentDetent = next
        } else if velocity < -velocityThreshold,
                  let prev = detents.last(where: { detentValue($0, in: screen) < current }) {
            currentDetent = prev
        } else {
            // Snap to nearest
            currentDetent = detents.min(by: {
                abs(detentValue($0, in: screen) - projected) < abs(detentValue($1, in: screen) - projected)
            }) ?? currentDetent
        }
        offsetY = 0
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
