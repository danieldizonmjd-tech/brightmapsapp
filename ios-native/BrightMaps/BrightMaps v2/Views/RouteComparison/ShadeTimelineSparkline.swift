import SwiftUI

// MARK: - ShadeTimelineSparkline
/// Mini chart showing shade coverage throughout the route duration
struct ShadeTimelineSparkline: View {
    let timeline: [ShadeTimepoint]
    let duration: Int
    
    @State private var animationProgress: CGFloat = 0
    
    private var gradientColors: [Color] {
        [.safeGreen, .skyBlue, .brightAmber, .dangerRed]
    }
    
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                // Background fill
                Path { path in
                    guard timeline.count > 1 else { return }
                    
                    let stepWidth = geo.size.width / CGFloat(max(timeline.count - 1, 1))
                    
                    path.move(to: CGPoint(x: 0, y: geo.size.height))
                    
                    for (index, point) in timeline.enumerated() {
                        let x = CGFloat(index) * stepWidth
                        let y = geo.size.height * CGFloat(1 - point.shade) * animationProgress
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [Color.safeGreen.opacity(0.3), Color.safeGreen.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                
                // Line
                Path { path in
                    guard timeline.count > 1 else { return }
                    
                    let stepWidth = geo.size.width / CGFloat(max(timeline.count - 1, 1))
                    
                    let startY = geo.size.height * CGFloat(1 - timeline[0].shade) * animationProgress
                    path.move(to: CGPoint(x: 0, y: startY))
                    
                    for (index, point) in timeline.enumerated().dropFirst() {
                        let x = CGFloat(index) * stepWidth
                        let y = geo.size.height * CGFloat(1 - point.shade) * animationProgress
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                .stroke(
                    LinearGradient(
                        colors: [.safeGreen, .skyBlue],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
                
                // Data points
                ForEach(Array(timeline.enumerated()), id: \.element.id) { index, point in
                    let stepWidth = geo.size.width / CGFloat(max(timeline.count - 1, 1))
                    let x = CGFloat(index) * stepWidth
                    let y = geo.size.height * CGFloat(1 - point.shade) * animationProgress
                    
                    Circle()
                        .fill(colorForShade(point.shade))
                        .frame(width: 6, height: 6)
                        .shadow(color: colorForShade(point.shade).opacity(0.5), radius: 2, x: 0, y: 1)
                        .position(x: x, y: y)
                        .opacity(animationProgress)
                }
            }
        }
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.labelPrimary.opacity(0.04))
        )
        .onAppear {
            withAnimation(.spring(response: 0.8, dampingFraction: 0.7).delay(0.2)) {
                animationProgress = 1
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }
    
    private func colorForShade(_ shade: Float) -> Color {
        switch shade {
        case 0.7...1.0: return .safeGreen
        case 0.5..<0.7: return .skyBlue
        case 0.3..<0.5: return .brightAmber
        default: return .dangerRed
        }
    }
    
    private var accessibilityDescription: String {
        guard !timeline.isEmpty else { return "No shade data" }
        let avgShade = timeline.reduce(0) { $0 + $1.shade } / Float(timeline.count)
        return "Shade timeline over \(duration) minutes. Average \(Int(avgShade * 100))% shaded."
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 24) {
        ShadeTimelineSparkline(
            timeline: [
                ShadeTimepoint(minute: 0, shade: 0.8),
                ShadeTimepoint(minute: 3, shade: 0.75),
                ShadeTimepoint(minute: 6, shade: 0.4),
                ShadeTimepoint(minute: 9, shade: 0.6),
                ShadeTimepoint(minute: 12, shade: 0.85),
                ShadeTimepoint(minute: 15, shade: 0.9)
            ],
            duration: 15
        )
        
        ShadeTimelineSparkline(
            timeline: [
                ShadeTimepoint(minute: 0, shade: 0.3),
                ShadeTimepoint(minute: 5, shade: 0.2),
                ShadeTimepoint(minute: 10, shade: 0.4),
                ShadeTimepoint(minute: 15, shade: 0.35),
                ShadeTimepoint(minute: 20, shade: 0.5)
            ],
            duration: 20
        )
    }
    .padding()
}
