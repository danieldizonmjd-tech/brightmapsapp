import SwiftUI

// MARK: - LayerScoreBar
/// Horizontal row showing all environmental layer scores with icons and mini bars
struct LayerScoreBar: View {
    let shade: Float
    let safety: Float
    let noise: Float
    let aqi: Float
    let green: Float
    
    var body: some View {
        HStack(spacing: 4) {
            ScoreSegment(icon: "sun.max.fill", score: shade, label: "Shade", iconColor: .brightAmber)
            ScoreSegment(icon: "shield.fill", score: safety, label: "Safety", iconColor: .safeGreen)
            ScoreSegment(icon: "speaker.slash.fill", score: noise, label: "Quiet", iconColor: .skyBlue)
            ScoreSegment(icon: "wind", score: aqi, label: "Air", iconColor: .sageGreen)
            ScoreSegment(icon: "leaf.fill", score: green, label: "Green", iconColor: .forestGreen)
        }
    }
}

// MARK: - ScoreSegment
/// Individual score with icon and animated bar
struct ScoreSegment: View {
    let icon: String
    let score: Float
    let label: String
    let iconColor: Color
    
    @State private var animatedFraction: CGFloat = 0
    
    private var barColor: Color {
        Color.scoreColor(for: score)
    }
    
    var body: some View {
        VStack(spacing: 4) {
            // Icon
            Image(systemName: icon)
                .font(.brightTiny.weight(.semibold))
                .foregroundStyle(score > 0.5 ? iconColor : iconColor.opacity(0.5))
            
            // Score bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Track
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color(UIColor.separator))
                        .frame(height: 4)
                    
                    // Fill
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barColor)
                        .frame(width: geo.size.width * animatedFraction, height: 4)
                }
            }
            .frame(height: 4)
            
            // Label (hidden by default, shown on tap/accessibility)
            Text(label)
                .font(.brightNano)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1)) {
                animatedFraction = CGFloat(min(max(score, 0), 1))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(Int(score * 100))%")
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 24) {
        LayerScoreBar(
            shade: 0.72,
            safety: 0.85,
            noise: 0.65,
            aqi: 0.70,
            green: 0.80
        )
        
        LayerScoreBar(
            shade: 0.45,
            safety: 0.50,
            noise: 0.35,
            aqi: 0.40,
            green: 0.30
        )
        
        LayerScoreBar(
            shade: 0.95,
            safety: 0.92,
            noise: 0.88,
            aqi: 0.90,
            green: 0.95
        )
    }
    .padding()
}
