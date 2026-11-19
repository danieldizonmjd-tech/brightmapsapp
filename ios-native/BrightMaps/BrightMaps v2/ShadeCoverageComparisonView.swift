import SwiftUI

// MARK: - ShadeCoverageComparisonView
// Shared between onboarding, Settings, and the Pro paywall. Tells the
// "nationwide estimate vs your city" story as a factor diagram — which
// inputs are actually feeding the route, and whether the result is a
// general estimate or something the app actively routes you through —
// rather than a bullet list or an abstract strip of colored segments.

struct ShadeCoverageComparisonView: View {
    /// Caption text color. Defaults to the adaptive Settings-screen color;
    /// pass an explicit color (e.g. Color.warmIvory.opacity(0.78)) on a
    /// surface that forces a fixed background regardless of system
    /// light/dark mode, like onboarding's dark forest screens.
    var captionColor: Color = .labelSecondary

    /// Which tab is selected on first appearance. Settings and the paywall
    /// default to the city tab since the user already has a home city in
    /// mind there; onboarding starts on "Nationwide" instead, so the
    /// everyone-gets-real-shade story is the first thing a new user reads
    /// rather than something they have to discover by tapping.
    init(captionColor: Color = .labelSecondary, startWithCityView: Bool = true) {
        self.captionColor = captionColor
        _showingCityView = State(initialValue: startWithCityView)
    }

    @State private var showingCityView: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $showingCityView) {
                Text("Nationwide").tag(false)
                Text("In a verified city").tag(true)
            }
            .pickerStyle(.segmented)

            ShadeFactorDiagram(showingCityView: showingCityView)
                .animation(.easeInOut(duration: 0.35), value: showingCityView)

            Group {
                if showingCityView {
                    Label {
                        Text("Tree canopy + modeled building shadows + time of day — BrightMaps actively routes you through this, not just past it.")
                    } icon: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Color.forestGreen)
                    }
                } else {
                    Label {
                        Text("Tree canopy only, everywhere in the US. A general estimate — it isn't verified or used to choose your path.")
                    } icon: {
                        Image(systemName: "leaf")
                            .foregroundStyle(Color.shadeUnknown)
                    }
                }
            }
            .font(.brightCaption)
            .foregroundStyle(captionColor)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
            .id(showingCityView ? "cityCaption" : "nationwideCaption")

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("Shade-aware routing is a BrightMaps Pro feature, in every city.")
                    .font(.brightNano.weight(.semibold))
            }
            .foregroundStyle(Color.proAccent)
        }
    }
}

// MARK: - ShadeFactorDiagram
// Three input factors feeding a result: which ones are "lit" depends on
// coverage tier. Nationwide only ever lights the tree-canopy factor and
// feeds a dashed "estimate" pill; a verified city lights all three and
// feeds a solid "actively routed" pill.

private struct ShadeFactorDiagram: View {
    let showingCityView: Bool

    private var factors: [(icon: String, label: String, active: Bool)] {
        [
            ("leaf.fill", "Tree canopy", true),
            ("building.2.fill", "Building shadows", showingCityView),
            ("clock.fill", "Time of day", showingCityView),
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                ForEach(factors, id: \.label) { factor in
                    factorChip(icon: factor.icon, label: factor.label, active: factor.active)
                }
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.labelTertiary)
                .padding(.horizontal, 10)

            resultPill
        }
        .padding(14)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(Color.forestGreen.opacity(0.14), lineWidth: 1)
        )
    }

    private func factorChip(icon: String, label: String, active: Bool) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(active ? Color.forestGreen.opacity(0.16) : Color.labelTertiary.opacity(0.10))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? Color.forestGreen : Color.labelTertiary)
            }
            Text(label)
                .font(.brightNano.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Color.labelPrimary : Color.labelTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var resultPill: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(showingCityView ? Color.forestGreen : Color.clear)
                    .frame(width: 46, height: 46)
                Circle()
                    .strokeBorder(
                        showingCityView ? Color.clear : Color.shadeUnknown,
                        style: StrokeStyle(lineWidth: 2, dash: showingCityView ? [] : [3, 4])
                    )
                    .frame(width: 46, height: 46)
                Image(systemName: showingCityView ? "checkmark" : "questionmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(showingCityView ? .white : Color.shadeUnknown)
            }
            Text(showingCityView ? "Routed" : "Estimate")
                .font(.brightNano.weight(.semibold))
                .foregroundStyle(showingCityView ? Color.forestGreen : Color.shadeUnknown)
        }
        .frame(width: 74)
    }
}

#Preview {
    ShadeCoverageComparisonView()
        .padding()
}
