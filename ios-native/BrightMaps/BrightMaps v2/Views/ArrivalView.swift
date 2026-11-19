import SwiftUI

// MARK: - ArrivalView
/// Full-screen arrival celebration with animated checkmark, comfort summary, and confetti.
// DESIGN NOTE: The unification spec describes a snapshot-shareable summary card
// (wordmark + hero score badge + shade strip + UIGraphicsImageRenderer share).
// That replaces the text ShareLink with new share behavior — out of scope for a
// visual-only pass; current share behavior left unchanged.
struct ArrivalView: View {
    @EnvironmentObject var appState: AppState
    var destination: Place

    @State private var showCheck = false
    @State private var checkTrimEnd: CGFloat = 0
    @State private var starRating: Int = 0
    @State private var starScales: [CGFloat] = [1, 1, 1, 1, 1]
    @State private var showParticles = true
    @State private var particlesOpacity: Double = 1.0
    @State private var showBuildingShadowCallout = false

    private let navGreen = Color.forestGreenLight
    private let darkPanel = Color.textPrimary
    private let warmBg = Color.surfacePrimary

    var body: some View {
        ZStack {
            // Background
            warmBg.ignoresSafeArea()

            // Leaf particle confetti
            if showParticles {
                TimelineView(.animation) { (timeline: TimelineViewDefaultContext) in
                    Canvas { (ctx: inout GraphicsContext, size: CGSize) in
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
                                          control1: .init(x: 7, y: -2),
                                          control2: .init(x: 7, y: 2))
                            leaf.addCurve(to: .init(x: 0, y: -6),
                                          control1: .init(x: -7, y: 2),
                                          control2: .init(x: -7, y: -2))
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

            // Content
            VStack(spacing: Spacing.lg) {
                Spacer()

                // Animated checkmark
                ZStack {
                    Circle()
                        .stroke(navGreen.opacity(0.2), lineWidth: 4)
                        .frame(width: 80, height: 80)

                    Circle()
                        .trim(from: 0, to: checkTrimEnd)
                        .stroke(navGreen, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 80, height: 80)
                        .rotationEffect(.degrees(-90))

                    if showCheck {
                        Image(systemName: "checkmark")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(navGreen)
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                // Title
                Text("Walk complete 🌿")
                    .font(.heroDisplay)
                    .foregroundStyle(darkPanel)

                // Destination name
                Text(destination.name)
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelSecondary)
                    .multilineTextAlignment(.center)

                // Comfort summary card
                comfortSummaryCard
                    .padding(.horizontal, Spacing.lg)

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

                Spacer()

                // Share walk
                if let route = appState.selectedRoute {
                    ShareLink(item: walkShareText(route: route, summary: appState.tripCompletionSummary)) {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Share this walk")
                                .font(.brightCaption)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(navGreen)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(navGreen.opacity(0.10))
                        .clipShape(Capsule())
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
                        .background(navGreen)
                        .clipShape(Capsule())
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xl)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) {
                checkTrimEnd = 1.0
            }
            showBuildingShadowCallout = if let route = appState.selectedRoute {
                BuildingShadowCalloutView.shouldShow(for: route)
            } else {
                false
            }
            appState.loadTripCompletionSummaryIfPossible()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                    showCheck = true
                }
            }
        }
    }

    // MARK: - Comfort Summary Card

    private var comfortSummaryCard: some View {
        VStack(spacing: Spacing.md) {
            if let route = appState.selectedRoute {
                // Shade headline
                ComfortStatRow(
                    icon: "leaf.fill",
                    iconColor: navGreen,
                    text: route.humanShadeSummary()
                )

                // Sun avoided
                let sunMin = route.directSunMinutes
                if sunMin > 0 {
                    ComfortStatRow(
                        icon: "sun.max.fill",
                        iconColor: Color.brightAmber,
                        text: "Avoided about \(sunMin) min of direct sun"
                    )
                }

                // Feels-like comparison (only when temp data is real)
                let tempF = appState.weatherData.tempF
                if tempF > 50 {
                    let feelsThis = route.estimatedFeelsLike(tempF: tempF, uvIndex: appState.weatherData.uvIndex)
                    let heatDiff  = Int(tempF) - feelsThis
                    if heatDiff > 1 {
                        ComfortStatRow(
                            icon: "thermometer.medium",
                            iconColor: Color.lightGreen,
                            text: "Felt about \(heatDiff)°F cooler on this route"
                        )
                    }
                }

                // Effort
                ComfortStatRow(
                    icon: "figure.walk",
                    iconColor: Color.labelSecondary,
                    text: route.effortNarrative.prefix(1).uppercased() + route.effortNarrative.dropFirst()
                )

                Divider().padding(.vertical, 2)

                // Comfort score row
                HStack {
                    Text("Comfort score")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                    Spacer()
                    Text("\(route.comfortScoreValue)")
                        .font(.sectionTitle)
                        .foregroundStyle(comfortScoreColor(route.comfortScoreValue))
                    + Text(" / 100")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelTertiary)
                }
            } else {
                // Fallback
                ComfortStatRow(icon: "leaf.fill", iconColor: navGreen, text: "Route complete")
            }

            if let route = appState.selectedRoute, route.shadeTier == "full_fusion" {
                Divider().padding(.vertical, 2)
                ShadeProfilePills(route: route)
                    .frame(maxWidth: .infinity, alignment: .leading)
                BuildingShadowCalloutView(isVisible: $showBuildingShadowCallout)
            }

            if let summary = appState.tripCompletionSummary {
                Divider().padding(.vertical, 2)
                backendSummaryRows(summary)
            } else if appState.tripCompletionLoading {
                Divider().padding(.vertical, 2)
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(navGreen)
                    Text("Building comfort summary")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                    Spacer()
                }
            }
        }
        .padding(Spacing.md)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 4)
    }

    private func backendSummaryRows(_ summary: TripCompletionSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summary.headline)
                .font(.brightCaption.weight(.bold))
                .foregroundStyle(darkPanel)
            Text(summary.body)
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TripStat(icon: "leaf.fill", value: "\(Int(summary.stats.shadePercent.rounded()))% shade")
                Spacer()
                TripStat(icon: "sun.max.fill", value: "\(summary.stats.sunAvoidedMinutes) min avoided")
            }
        }
    }

    private var comfortColor: Color {
        let score = appState.liveComfortScore
        if score >= 70 { return .safeGreen }
        if score >= 40 { return .warningAmber }
        return .dangerRed
    }

    private func comfortScoreColor(_ score: Int) -> Color {
        score >= 70 ? .safeGreen : score >= 40 ? .warningAmber : .dangerRed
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
    private func walkShareText(route: Route, summary: TripCompletionSummary?) -> String {
        if let card = summary?.shareableCard {
            return "\(card.headline)\n\(card.subheadline)\nwalksmarter.app"
        }
        let shade = Int(route.shadeScore.rounded())
        let score = route.comfortScoreValue
        let dest = destination.name
        return "Just walked to \(dest) with BrightMaps 🌿\n\(shade)% shaded · Comfort score \(score)/100\n\(route.humanShadeSummary())\nwalksmarter.app"
    }
}

private struct ComfortStatRow: View {
    var icon: String
    var iconColor: Color
    var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 22)
            Text(text)
                .font(.brightCaption)
                .foregroundStyle(Color.labelPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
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
