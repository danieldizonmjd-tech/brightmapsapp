import SwiftUI

struct RestStopPreferenceRow: View {
    let isEnabled: Bool
    let isLocked: Bool
    let isLoading: Bool
    let error: String?
    let onToggle: (Bool) -> Void
    let onUnlock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "toilet")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isLocked ? Color(hex: "#BA7517") : Color(hex: "#0F6E56"))
                    .frame(width: 28, height: 28)
                    .background((isLocked ? Color(hex: "#BA7517") : Color(hex: "#0F6E56")).opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a rest stop")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#1C3A2B"))
                    if isLocked {
                        Label("BrightMaps Pro", systemImage: "lock.fill")
                            .font(.brightNano.weight(.black))
                            .foregroundStyle(Color(hex: "#BA7517"))
                    } else if isLoading {
                        Text("Finding restroom stops along this route")
                            .font(.brightNano.weight(.semibold))
                            .foregroundStyle(Color.labelSecondary)
                    } else if let error {
                        Text(error)
                            .font(.brightNano.weight(.semibold))
                            .foregroundStyle(Color(hex: "#BA7517"))
                    }
                }

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { value in
                            if isLocked {
                                onUnlock()
                            } else {
                                onToggle(value)
                            }
                        }
                    )
                )
                .labelsHidden()
                .tint(Color(hex: "#0F6E56"))
                .disabled(isLocked)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if isLocked {
                    onUnlock()
                }
            }
        }
        .accessibilityLabel("Add rest stop, \(isEnabled ? "enabled" : "disabled")")
    }
}

#Preview {
    VStack(spacing: 20) {
        RestStopPreferenceRow(isEnabled: true, isLocked: false, isLoading: false, error: nil, onToggle: { _ in }, onUnlock: {})
        RestStopPreferenceRow(isEnabled: false, isLocked: true, isLoading: false, error: nil, onToggle: { _ in }, onUnlock: {})
    }
    .padding()
}

