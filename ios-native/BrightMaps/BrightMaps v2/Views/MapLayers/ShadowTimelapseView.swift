import SwiftUI

// MARK: - Shadow Time-lapse View

/// Interactive slider for previewing shadow positions at different hours of the day.
/// Enables "sun study" feature — see how shadows shift throughout the day.
struct ShadowTimelapseView: View {
    @ObservedObject var controller: ShadowOverlayController
    
    @State private var previewHour: Double = 12
    @State private var isPlaying = false
    @State private var playbackTimer: Timer?
    
    private let minHour: Double = 6   // 6 AM
    private let maxHour: Double = 20  // 8 PM
    
    var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack {
                Label("Shadow Preview", systemImage: "sun.and.horizon.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                
                Spacer()
                
                if controller.isLoading {
                    ProgressView()
                        .scaleEffect(0.7)
                }
            }
            
            // Time display
            HStack(spacing: 4) {
                Image(systemName: sunIcon(for: Int(previewHour)))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(sunColor(for: Int(previewHour)))
                
                Text(formattedTime(Int(previewHour)))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            
            // Slider
            HStack(spacing: 12) {
                Text("6AM")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                
                Slider(value: $previewHour, in: minHour...maxHour, step: 1)
                    .tint(.skyBlue)
                    .onChange(of: previewHour) { oldValue, newValue in
                        guard oldValue != newValue else { return }
                        updateShadows(hour: Int(newValue))
                    }
                
                Text("8PM")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            
            // Playback controls
            HStack(spacing: 16) {
                // Reset to current time
                Button {
                    resetToCurrentTime()
                } label: {
                    Label("Now", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                
                Spacer()
                
                // Play/Pause animation
                Button {
                    togglePlayback()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.skyBlue, in: Circle())
                        .shadow(color: Color.skyBlue.opacity(0.4), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                
                Spacer()
                
                // Step forward
                HStack(spacing: 8) {
                    Button {
                        stepHour(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(previewHour <= minHour)
                    
                    Button {
                        stepHour(1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(previewHour >= maxHour)
                }
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.15), radius: 12, x: 0, y: 4)
        .onDisappear {
            stopPlayback()
        }
    }
    
    // MARK: - Helpers
    
    private func formattedTime(_ hour: Int) -> String {
        if hour == 12 {
            return "12:00 PM"
        } else if hour == 0 || hour == 24 {
            return "12:00 AM"
        } else if hour > 12 {
            return "\(hour - 12):00 PM"
        } else {
            return "\(hour):00 AM"
        }
    }
    
    private func sunIcon(for hour: Int) -> String {
        switch hour {
        case 6...7:   return "sunrise.fill"
        case 8...10:  return "sun.and.horizon.fill"
        case 11...15: return "sun.max.fill"
        case 16...17: return "sun.haze.fill"
        case 18...19: return "sunset.fill"
        default:      return "moon.stars.fill"
        }
    }
    
    private func sunColor(for hour: Int) -> Color {
        switch hour {
        case 6...7:   return .orange
        case 8...10:  return Color(hex: "#FBBF24")
        case 11...15: return Color(hex: "#F59E0B")
        case 16...17: return .orange
        case 18...19: return Color(hex: "#EA580C")
        default:      return .indigo
        }
    }
    
    private func updateShadows(hour: Int) {
        Task {
            await controller.updateShadowsForTime(hour: hour)
        }
    }
    
    private func resetToCurrentTime() {
        let calendar = Calendar.current
        let currentHour = calendar.component(.hour, from: Date())
        let clampedHour = min(max(Double(currentHour), minHour), maxHour)
        
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            previewHour = clampedHour
        }
        updateShadows(hour: Int(clampedHour))
    }
    
    private func stepHour(_ delta: Int) {
        let newHour = min(max(previewHour + Double(delta), minHour), maxHour)
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
            previewHour = newHour
        }
        updateShadows(hour: Int(newHour))
    }
    
    private func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }
    
    private func startPlayback() {
        isPlaying = true
        
        // Reset to start if at end
        if previewHour >= maxHour {
            previewHour = minHour
        }
        
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
            Task { @MainActor in
                if previewHour >= maxHour {
                    stopPlayback()
                } else {
                    withAnimation(.linear(duration: 0.3)) {
                        previewHour += 1
                    }
                    updateShadows(hour: Int(previewHour))
                }
            }
        }
    }
    
    private func stopPlayback() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
    }
}

// MARK: - Compact Time-lapse Slider

/// Minimal horizontal time-lapse slider for inline use.
struct ShadowTimelapseSlider: View {
    @ObservedObject var controller: ShadowOverlayController
    @Binding var previewHour: Int
    
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sunrise.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.orange)
            
            Slider(
                value: Binding(
                    get: { Double(previewHour) },
                    set: { previewHour = Int($0) }
                ),
                in: 6...20,
                step: 1
            )
            .tint(.skyBlue)
            .onChange(of: previewHour) { _, newValue in
                Task {
                    await controller.updateShadowsForTime(hour: newValue)
                }
            }
            
            Image(systemName: "sunset.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.orange)
            
            Text("\(previewHour):00")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Preview

#Preview("Shadow Timelapse") {
    ZStack {
        Color.gray.opacity(0.3).ignoresSafeArea()
        
        VStack(spacing: 20) {
            ShadowTimelapseView(controller: ShadowOverlayController())
                .frame(width: 280)
            
            ShadowTimelapseSlider(
                controller: ShadowOverlayController(),
                previewHour: .constant(14)
            )
            .frame(width: 300)
        }
    }
}
