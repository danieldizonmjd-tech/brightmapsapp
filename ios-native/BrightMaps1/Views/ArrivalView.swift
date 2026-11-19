import SwiftUI

// MARK: - ArrivalView
struct ArrivalView: View {
    @EnvironmentObject var appState: AppState
    var destination: Place

    @State private var starRating: Int = 0
    @State private var starScales: [CGFloat] = [1, 1, 1, 1, 1]
    @State private var showParticles = true
    @State private var particlesOpacity: Double = 1.0

    var body: some View {
        ZStack {
            // Leaf particle confetti
            if showParticles {
                TimelineView(.animation) { timeline in
                    Canvas { ctx, size in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        for i in 0..<40 {
                            let seed = Double(i)
                            let xStart = (sin(seed * 1.37) * 0.5 + 0.5) * size.width
                            let speed = 60 + (seed.truncatingRemainder(dividingBy: 3)) * 30
                            let delay = seed * 0.075
                            let elapsed = max(0, (t.truncatingRemainder(dividingBy: 3.5)) - delay)
                            let y = elapsed * speed
                            guard y < size.height + 20 else { continue }
                            let x = xStart + sin(elapsed * 1.5 + seed) * 18
                            let rotation = elapsed * 120 + seed * 45

                            let colors: [Color] = [.sageGreen, .brightAmber, .skyBlue, .warmIvory]
                            let color = colors[i % colors.count]

                            ctx.translateBy(x: x, y: y)
                            ctx.rotate(by: .degrees(rotation))

                            var leaf = Path()
                            leaf.move(to: .init(x: 0, y: -6))
                            leaf.addCurve(to: .init(x: 0, y: 6),
                                          controlPoint1: .init(x: 7, y: -2),
                                          controlPoint2: .init(x: 7, y: 2))
                            leaf.addCurve(to: .init(x: 0, y: -6),
                                          controlPoint1: .init(x: -7, y: 2),
                                          controlPoint2: .init(x: -7, y: -2))
                            ctx.fill(leaf, with: .color(color.opacity(0.85)))
                            ctx.translateBy(x: -x, y: -y)
                            ctx.rotate(by: .degrees(-rotation))
                        }
                    }
                }
                .ignoresSafeArea()
                .opacity(particlesOpacity)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        withAnimation(.easeOut(duration: 0.8)) {
                            particlesOpacity = 0
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            showParticles = false
                        }
                    }
                }
            }

            // Arrival card
            VStack(spacing: Spacing.lg) {
                // Header
                VStack(spacing: 8) {
                    Text("You arrived! 🌿")
                        .font(.brightHeadline)
                        .foregroundStyle(Color.forestGreen)

                    Text(destination.name)
                        .font(.brightTitle)
                        .foregroundStyle(Color.labelPrimary)
                        .multilineTextAlignment(.center)
                }

                // Trip summary
                HStack(spacing: Spacing.md) {
                    if let route = appState.selectedRoute {
                        TripStat(icon: "clock", value: "\(route.durationMinutes) min")
                        Text("·").foregroundStyle(Color.labelTertiary)
                        TripStat(icon: "figure.walk", value: String(format: "%.1f mi", route.distanceMiles))
                        Text("·").foregroundStyle(Color.labelTertiary)
                    }
                    EnvironmentBadge(type: .shade,
                                     value: "\(appState.environmentConditions.shadePercent)%",
                                     label: "Shade")
                }
                .font(.brightCaption)

                // Star rating
                VStack(spacing: 8) {
                    Text("How was this route?")
                        .font(.brightMicro)
                        .tracking(0.8)
                        .foregroundStyle(Color.labelSecondary)

                    HStack(spacing: 8) {
                        ForEach(1...5, id: \.self) { star in
                            Image(systemName: star <= starRating ? "star.fill" : "star")
                                .font(.system(size: 24))
                                .foregroundStyle(star <= starRating ? Color.brightAmber : Color.labelTertiary)
                                .scaleEffect(starScales[star - 1])
                                .onTapGesture {
                                    animateStarTap(upTo: star)
                                }
                        }
                    }
                }

                // Done button
                Button {
                    appState.activeSheet = nil
                    appState.endNavigation()
                } label: {
                    Text("Done")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Color.forestGreen)
                        .clipShape(Capsule())
                }
            }
            .padding(Spacing.xl)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .shadow(color: ShadowToken.float.color, radius: ShadowToken.float.radius,
                    x: ShadowToken.float.x, y: ShadowToken.float.y)
            .padding(.horizontal, Spacing.lg)
        }
    }

    private func animateStarTap(upTo rating: Int) {
        starRating = rating
        for i in 0..<rating {
            let delay = Double(i) * 0.04
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) {
                    starScales[i] = 1.4
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.spring(response: 0.3)) {
                        starScales[i] = 1.0
                    }
                }
            }
        }
    }
}

private struct TripStat: View {
    var icon: String
    var value: String
    var body: some View {
        Label(value, systemImage: icon)
            .font(.brightCaption)
            .foregroundStyle(Color.labelSecondary)
    }
}

#Preview {
    ZStack {
        Color.black.opacity(0.4).ignoresSafeArea()
        ArrivalView(destination: Place.hardcodedPlaces[1])
            .environmentObject(AppState())
    }
}
