import SwiftUI

// MARK: - Shadow Tokens
struct ShadowToken {
    let color: Color
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
}

enum BrightTextScale {
    static let dense: CGFloat = 0.62
    static let compact: CGFloat = 0.72
    static let readable: CGFloat = 0.82
}

extension ShadowToken {
    static let card  = ShadowToken(color: .black.opacity(0.08), radius: 12, x: 0, y: 4)
    static let float = ShadowToken(color: .black.opacity(0.14), radius: 20, x: 0, y: 8)
    static let sheet = ShadowToken(color: .black.opacity(0.18), radius: 32, x: 0, y: -4)
}

// MARK: - ViewModifiers

private struct CardStyleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .shadow(color: ShadowToken.card.color, radius: ShadowToken.card.radius,
                    x: ShadowToken.card.x, y: ShadowToken.card.y)
    }
}

private struct FloatStyleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .shadow(color: ShadowToken.float.color, radius: ShadowToken.float.radius,
                    x: ShadowToken.float.x, y: ShadowToken.float.y)
    }
}

private struct SheetStyleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.sheetBackground)
            .clipShape(
                UnevenRoundedRectangle(
                    cornerRadii: .init(topLeading: Radius.xl, bottomLeading: 0,
                                       bottomTrailing: 0, topTrailing: Radius.xl),
                    style: .continuous
                )
            )
            .shadow(color: ShadowToken.sheet.color, radius: ShadowToken.sheet.radius,
                    x: ShadowToken.sheet.x, y: ShadowToken.sheet.y)
    }
}

// MARK: - View Extensions
extension View {
    func cardStyle() -> some View {
        modifier(CardStyleModifier())
    }

    func floatStyle() -> some View {
        modifier(FloatStyleModifier())
    }

    func sheetStyle() -> some View {
        modifier(SheetStyleModifier())
    }

    func brightSingleLineFit(minimumScale: CGFloat = BrightTextScale.compact) -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(minimumScale)
            .allowsTightening(true)
            .truncationMode(.tail)
    }

    func brightTwoLineFit(minimumScale: CGFloat = BrightTextScale.readable) -> some View {
        self
            .lineLimit(2)
            .minimumScaleFactor(minimumScale)
            .allowsTightening(true)
            .truncationMode(.tail)
    }

    func brightWrappingText() -> some View {
        self
            .fixedSize(horizontal: false, vertical: true)
    }
}
