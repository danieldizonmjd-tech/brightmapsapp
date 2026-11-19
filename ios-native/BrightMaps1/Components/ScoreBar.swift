import SwiftUI

// MARK: - ScoreBar
struct ScoreBar: View {
    var label: String
    var score: Double      // 0–100
    var index: Int = 0

    @State private var animatedFraction: CGFloat = 0

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.brightMicro)
                .foregroundStyle(Color.labelTertiary)
                .frame(width: 36, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Background track
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(UIColor.separator))
                        .frame(height: 4)

                    // Fill bar
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.scoreBarLow, .scoreBarHigh],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * animatedFraction, height: 4)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .onAppear {
                    withAnimation(
                        .spring(response: 0.7, dampingFraction: 0.75)
                        .delay(Double(index) * 0.08)
                    ) {
                        animatedFraction = CGFloat(score) / 100.0
                    }
                }
            }
            .frame(height: 4)
        }
    }
}

#Preview {
    VStack(spacing: 12) {
        ScoreBar(label: "Shade", score: 68, index: 0)
        ScoreBar(label: "Air",   score: 82, index: 1)
        ScoreBar(label: "Noise", score: 45, index: 2)
    }
    .padding()
    .frame(width: 200)
}
