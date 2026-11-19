import SwiftUI

/// Ambient backdrop shared by every onboarding step: forest base with two slow-drifting,
/// heavily blurred glow blobs in brand amber/canopy-green. Replaces a flat solid fill
/// so the screens feel alive without competing with foreground content.
struct OnboardingBackdrop: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            Color.brightMapsForest

            Circle()
                .fill(Color.brightMapsAmber.opacity(0.16))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: drift ? 120 : 70, y: drift ? -300 : -260)

            Circle()
                .fill(Color.shadeTree.opacity(0.22))
                .frame(width: 280, height: 280)
                .blur(radius: 80)
                .offset(x: drift ? -130 : -80, y: drift ? 360 : 320)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.breathe) {
                drift = true
            }
        }
    }
}

/// Scale-down-on-press feedback for onboarding CTAs.
struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(BrightMapsTheme.Anim.snap, value: configuration.isPressed)
    }
}

/// Fades and rises content in on appear, staggered by `index` — gives each onboarding
/// screen a choreographed entrance instead of popping in all at once. Since each step
/// view is recreated on navigation (`.id(coordinator.currentStep)`), `onAppear` refires
/// every time the screen is shown.
private struct OnboardingRevealModifier: ViewModifier {
    let index: Int
    @State private var revealed = false

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 16)
            .onAppear {
                withAnimation(BrightMapsTheme.Anim.reveal.delay(Double(index) * 0.09)) {
                    revealed = true
                }
            }
    }
}

extension View {
    func onboardingReveal(_ index: Int) -> some View {
        modifier(OnboardingRevealModifier(index: index))
    }
}

/// Slow breathing ring used behind hero icons on the location and finale screens.
struct OnboardingBreathingRing: View {
    var diameter: CGFloat = 190
    var color: Color = .brightMapsAmber
    @State private var pulse = false

    var body: some View {
        Circle()
            .stroke(color.opacity(pulse ? 0.05 : 0.22), lineWidth: 1.5)
            .frame(width: pulse ? diameter * 1.12 : diameter, height: pulse ? diameter * 1.12 : diameter)
            .onAppear {
                withAnimation(BrightMapsTheme.Anim.breathe) {
                    pulse = true
                }
            }
    }
}
