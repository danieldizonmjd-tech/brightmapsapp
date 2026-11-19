import SwiftUI

protocol NavWidget: View {
    var navState: LiveNavState { get }
    var widgetType: NavWidgetType { get }
}

enum NavWidgetLayoutStyle: Equatable {
    case regular
    case compactWide
}

private struct NavWidgetLayoutStyleKey: EnvironmentKey {
    static let defaultValue: NavWidgetLayoutStyle = .regular
}

extension EnvironmentValues {
    var navWidgetLayoutStyle: NavWidgetLayoutStyle {
        get { self[NavWidgetLayoutStyleKey.self] }
        set { self[NavWidgetLayoutStyleKey.self] = newValue }
    }
}

struct WidgetContainer<Content: View>: View {
    let widgetType: NavWidgetType
    let isEditMode: Bool
    let layoutMode: WidgetLayoutMode
    let onRemove: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.white)
                .tint(.white)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(widgetType.navWidgetBackgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)

            if isEditMode {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: layoutMode == .portrait ? 20 : 24, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.black.opacity(0.50))
                        .shadow(color: .black.opacity(0.28), radius: 3, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .offset(x: 8, y: -8)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Remove \(widgetType.displayName)")
            }
        }
    }

    private var cornerRadius: CGFloat { 16 }
}

struct WidgetLabelText: View {
    let text: String
    @Environment(\.navWidgetLayoutStyle) private var layoutStyle

    var body: some View {
        Text(text.uppercased())
            .font(.custom("Plus Jakarta Sans", size: layoutStyle == .compactWide ? 9.5 : 11, relativeTo: .caption2).weight(.semibold))
            .foregroundStyle(Color(hex: "#DDEFE6").opacity(0.78))
            .tracking(layoutStyle == .compactWide ? 0.45 : 0.7)
            .brightSingleLineFit(minimumScale: BrightTextScale.compact)
    }
}
