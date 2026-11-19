import SwiftUI

struct NavControlBarView: View {
    @ObservedObject var navState: LiveNavState
    let voiceManager: VoiceGuidanceManager
    let onShowFullRoute: () -> Void
    let onRecenter: () -> Void
    let onEndNavigation: () -> Void

    @State private var showEndConfirm = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(remainingDurationString)
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(Color.forestGreen)
                    .contentTransition(.numericText())
                    .brightSingleLineFit(minimumScale: BrightTextScale.dense)
                Text("ETA \(arrivalTimeString)")
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .foregroundStyle(Color.forestGreen.opacity(0.78))
                    .contentTransition(.numericText())
                    .brightSingleLineFit(minimumScale: BrightTextScale.compact)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)

            divider

            metricColumn(
                value: String(format: "%.1f mi", navState.remainingDistanceMiles),
                label: "remaining",
                color: Color.forestGreen
            )

            divider

            HStack(spacing: 8) {
                controlButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    accessibilityLabel: "Show full route",
                    action: onShowFullRoute
                )

                controlButton(
                    systemName: "location.north.fill",
                    accessibilityLabel: "Recenter map",
                    action: onRecenter
                )

                controlButton(
                    systemName: voiceManager.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    accessibilityLabel: voiceManager.isMuted ? "Unmute voice guidance" : "Mute voice guidance",
                    isActive: !voiceManager.isMuted
                ) {
                    voiceManager.isMuted.toggle()
                }

                Button {
                    showEndConfirm = true
                } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(hex: "#E24B4A").opacity(0.20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(hex: "#E24B4A").opacity(0.40), lineWidth: 0.5)
                        )
                        .overlay(
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(hex: "#E24B4A"))
                        )
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End navigation")
                .alert("End Navigation?", isPresented: $showEndConfirm) {
                    Button("End", role: .destructive) { onEndNavigation() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your route progress will be lost.")
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                // Adaptive: near-white in light mode, dark green in dark mode.
                // The forestGreen text/icons are already adaptive (mint in dark),
                // so they stay readable on the dark surface.
                .fill(Color.adaptive(light: "#FBFDFA", dark: "#13241B"))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.forestGreen.opacity(0.18), lineWidth: 1)
                )
        )
        .shadow(color: Color.canopyGreen.opacity(0.18), radius: 8, x: 0, y: 3)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.forestGreen.opacity(0.16))
            .frame(width: 0.5, height: 28)
    }

    private func metricColumn(value: String, label: String, color: Color) -> some View {
        VStack(alignment: .center, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .brightSingleLineFit(minimumScale: BrightTextScale.dense)
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Color.forestGreen.opacity(0.48))
                .brightSingleLineFit(minimumScale: BrightTextScale.compact)
        }
        .frame(maxWidth: .infinity)
    }

    private func controlButton(
        systemName: String,
        accessibilityLabel: String,
        isActive: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isActive ? Color.forestGreen : Color.forestGreen.opacity(0.45))
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? Color.forestGreen.opacity(0.10) : Color.forestGreen.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.forestGreen.opacity(isActive ? 0.20 : 0.10), lineWidth: 0.5)
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var arrivalTimeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm"
        return formatter.string(from: navState.estimatedArrivalTime)
    }

    private var remainingDurationString: String {
        let minutes = max(0, navState.remainingMinutes)
        if minutes <= 0 { return "Now" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let mins = minutes % 60
        return mins == 0 ? "\(hours) hr" : "\(hours)h \(mins)m"
    }
}

#Preview("Nav Control Bar") {
    NavControlBarView(
        navState: .preview,
        voiceManager: VoiceGuidanceManager(),
        onShowFullRoute: {},
        onRecenter: {},
        onEndNavigation: {}
    )
    .padding()
    .background(Color(hex: "#0f1a12"))
}
