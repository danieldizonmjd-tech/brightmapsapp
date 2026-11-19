import SwiftUI

/// Collects the global (screen-space) frame of every element that opts into the
/// first-run tour via `.tooltipTarget(_:)`. The tour overlay reads these frames
/// so each coach mark spotlights the element in its *actual* on-screen location,
/// regardless of layout, safe-area, or device size.
struct TooltipFramesKey: PreferenceKey {
    static let defaultValue: [TooltipStep: CGRect] = [:]

    static func reduce(value: inout [TooltipStep: CGRect], nextValue: () -> [TooltipStep: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Reports this view's global frame for the tooltip identified by `step`.
    /// Attach to the real UI element (search bar, route card, nav widget, …).
    func tooltipTarget(_ step: TooltipStep) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TooltipFramesKey.self,
                    value: [step: proxy.frame(in: .global)]
                )
            }
        )
    }

    /// Conditionally reports a tooltip frame — e.g., only the first route card in
    /// a list should anchor the `.routeCard` step.
    @ViewBuilder
    func tooltipTarget(_ step: TooltipStep, active: Bool) -> some View {
        if active { tooltipTarget(step) } else { self }
    }
}
