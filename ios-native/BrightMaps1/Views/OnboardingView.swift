import SwiftUI

// MARK: - OnboardingView
struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager

    @State private var currentPage = 0

    var body: some View {
        TabView(selection: $currentPage) {
            page1.tag(0)
            page2.tag(1)
            page3.tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: currentPage)
    }

    // MARK: Page 1 — Brand
    private var page1: some View {
        ZStack {
            Color.forestGreen.ignoresSafeArea()

            VStack(spacing: Spacing.xl) {
                Spacer()

                // Logomark: sun with leaf rays
                logomark

                VStack(spacing: 12) {
                    Text("BrightMaps")
                        .font(.brightTitle)
                        .fontWeight(.bold)
                        .foregroundStyle(Color.warmIvory)

                    Text("The city, on foot.")
                        .font(.brightBody)
                        .foregroundStyle(Color.warmIvory.opacity(0.70))
                }

                Spacer()

                Button {
                    withAnimation { currentPage = 1 }
                } label: {
                    Text("Get Started")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.forestGreen)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Color.warmIvory)
                        .clipShape(Capsule())
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: Page 2 — Features
    private var page2: some View {
        ZStack {
            Color.warmIvory.ignoresSafeArea()

            VStack(alignment: .leading, spacing: Spacing.xl) {
                Spacer()

                Text("Navigate smarter.")
                    .font(.brightTitle)
                    .foregroundStyle(Color.forestGreen)
                    .padding(.horizontal, Spacing.xl)

                VStack(spacing: Spacing.lg) {
                    featureRow(
                        icon: "leaf.fill",
                        color: .sageGreen,
                        headline: "Greenest routes",
                        body: "Discover shaded, tree-lined paths that keep you cool and calm."
                    )
                    featureRow(
                        icon: "wind",
                        color: .skyBlue,
                        headline: "Real-time air quality",
                        body: "Avoid poor air zones with live AQI overlays on your route."
                    )
                    featureRow(
                        icon: "ear.fill",
                        color: .brightAmber,
                        headline: "Quiet streets",
                        body: "Find peaceful routes away from traffic noise and construction."
                    )
                }
                .padding(.horizontal, Spacing.xl)

                Spacer()

                Button {
                    withAnimation { currentPage = 2 }
                } label: {
                    Text("Next")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.warmIvory)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Color.forestGreen)
                        .clipShape(Capsule())
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: Page 3 — Location permission
    private var page3: some View {
        ZStack {
            Color.warmIvory.ignoresSafeArea()

            VStack(spacing: Spacing.xl) {
                Spacer()

                // City skyline illustration
                cityskyline
                    .padding(.horizontal, Spacing.xl)

                VStack(spacing: 12) {
                    Text("Your city, your way.")
                        .font(.brightTitle)
                        .foregroundStyle(Color.forestGreen)
                        .multilineTextAlignment(.center)

                    Text("BrightMaps uses your location to find routes near you and surface real-time conditions. We never store or share your location history.")
                        .font(.brightBody)
                        .foregroundStyle(Color.labelSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.md)
                }

                Spacer()

                VStack(spacing: 14) {
                    Button {
                        locationManager.requestLocationPermission()
                        completeOnboarding()
                    } label: {
                        Label("Allow Location", systemImage: "location.fill")
                            .font(.brightSubhead)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.warmIvory)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(Color.forestGreen)
                            .clipShape(Capsule())
                    }

                    Button {
                        completeOnboarding()
                    } label: {
                        Text("Maybe Later")
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: Logomark
    private var logomark: some View {
        ZStack {
            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                let r: CGFloat = size.width * 0.28
                // Sun rays as leaf shapes
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4
                    let rx = cx + cos(angle) * r * 1.45
                    let ry = cy + sin(angle) * r * 1.45
                    var leaf = Path()
                    leaf.move(to: .init(x: cx, y: cy))
                    leaf.addCurve(
                        to: .init(x: rx, y: ry),
                        controlPoint1: .init(x: cx + cos(angle + 0.4) * r, y: cy + sin(angle + 0.4) * r),
                        controlPoint2: .init(x: rx - cos(angle - 0.4) * r * 0.4, y: ry - sin(angle - 0.4) * r * 0.4)
                    )
                    leaf.addCurve(
                        to: .init(x: cx, y: cy),
                        controlPoint1: .init(x: rx - cos(angle + 0.4) * r * 0.4, y: ry - sin(angle + 0.4) * r * 0.4),
                        controlPoint2: .init(x: cx + cos(angle - 0.4) * r, y: cy + sin(angle - 0.4) * r)
                    )
                    ctx.fill(leaf, with: .color(Color.warmIvory.opacity(0.7)))
                }
                // Center circle
                ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                         with: .color(Color.warmIvory))
                // Leaf detail in center
                var centerLeaf = Path()
                centerLeaf.move(to: .init(x: cx, y: cy - r * 0.55))
                centerLeaf.addCurve(
                    to: .init(x: cx, y: cy + r * 0.55),
                    controlPoint1: .init(x: cx + r * 0.55, y: cy - r * 0.15),
                    controlPoint2: .init(x: cx + r * 0.55, y: cy + r * 0.15)
                )
                centerLeaf.addCurve(
                    to: .init(x: cx, y: cy - r * 0.55),
                    controlPoint1: .init(x: cx - r * 0.55, y: cy + r * 0.15),
                    controlPoint2: .init(x: cx - r * 0.55, y: cy - r * 0.15)
                )
                ctx.fill(centerLeaf, with: .color(Color.forestGreen))
            }
            .frame(width: 80, height: 80)
        }
    }

    // MARK: City skyline illustration
    private var cityskyline: some View {
        Canvas { ctx, size in
            let baseY = size.height * 0.75
            let buildings: [(CGFloat, CGFloat, CGFloat)] = [
                (0.05, 0.45, 0.12),
                (0.12, 0.30, 0.10),
                (0.20, 0.55, 0.14),
                (0.32, 0.25, 0.08),
                (0.38, 0.65, 0.18),
                (0.55, 0.40, 0.12),
                (0.65, 0.50, 0.16),
                (0.78, 0.35, 0.10),
                (0.86, 0.60, 0.12)
            ]
            for (xFrac, hFrac, wFrac) in buildings {
                let w = size.width * wFrac
                let h = size.height * hFrac
                let x = size.width * xFrac
                let rect = CGRect(x: x, y: baseY - h, width: w, height: h + size.height * 0.25)
                ctx.fill(
                    Path(RoundedRect(rect: rect, cornerSize: .init(width: 2, height: 2), style: .continuous)),
                    with: .color(Color.sageGreen.opacity(0.55))
                )
            }
            // Ground line
            var ground = Path()
            ground.move(to: .init(x: 0, y: baseY))
            ground.addLine(to: .init(x: size.width, y: baseY))
            ctx.stroke(ground, with: .color(Color.sageGreen.opacity(0.3)), lineWidth: 1.5)
        }
        .frame(height: 120)
    }

    private func featureRow(icon: String, color: Color, headline: String, body: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Circle()
                .fill(color.opacity(0.15))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(color)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.brightSubhead)
                    .foregroundStyle(Color.labelPrimary)
                Text(body)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
        }
    }

    private func completeOnboarding() {
        withAnimation(.easeInOut(duration: 0.5)) {
            appState.hasCompletedOnboarding = true
        }
    }
}

#Preview {
    OnboardingView()
        .environmentObject(AppState())
        .environmentObject(LocationManager())
}
