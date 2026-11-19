import SwiftUI

// MARK: - OnboardingView
/// 3-screen emotional onboarding flow.
/// Screen 1: The Problem (split comparison, temperature drop animation)
/// Screen 2: The Canvas Awakens (environment coming alive)
/// Screen 3: Make it personal (walking time + priorities)
struct OnboardingView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager

    @State private var currentPage = 0

    var body: some View {
        ZStack {
            switch currentPage {
            case 0: screen1.transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
            case 1: screen2.transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            case 2: screen3.transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            default: screen4.transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(BrightMapsTheme.Anim.reveal, value: currentPage)
        .ignoresSafeArea()
    }

    // MARK: — Screen 1: The Problem

    private var screen1: some View {
        ZStack {
            Color.warmIvory.ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                BrightMapsOnboardingLogoHero()
                    .frame(height: 280)
                    .padding(.horizontal, Spacing.xl)

                VStack(spacing: 14) {
                    Text("Same walk.\nCompletely different experience.")
                        .font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundStyle(Color(hex: "1C3A2E"))
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)

                    Text("BrightMaps finds the shaded, comfortable route — before you step outside.")
                        .font(.brightBody)
                        .foregroundStyle(Color.labelSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xl)

                Spacer()

                ctaButton(label: "Show me", icon: "arrow.right") {
                    currentPage = 1
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: — Screen 2: The Canvas Awakens

    private var screen2: some View {
        ZStack {
            Color(hex: "0F2419").ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                CanvasAwakeningView()
                    .frame(height: 260)

                VStack(spacing: 14) {
                    Text("BrightMaps reads the city\nso your body doesn't have to.")
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundStyle(Color.warmIvory)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)

                    Text("Shade coverage, UV, air quality, and safety — all woven into every route.")
                        .font(.brightBody)
                        .foregroundStyle(Color.warmIvory.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xl)

                Spacer()

                ctaButton(label: "I'm in", icon: "arrow.right", dark: false) {
                    currentPage = 2
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: — Screen 3: Make it personal

    private var screen3: some View {
        PersonalizationScreen(
            onComplete: { currentPage = 3 }
        )
        .environmentObject(appState)
    }

    // MARK: — Screen 4: Location permission pre-screen

    private var screen4: some View {
        LocationPermissionScreen {
            locationManager.requestLocationPermission()
            completeOnboarding()
        }
    }

    // MARK: — Helpers

    @ViewBuilder
    private func ctaButton(label: String, icon: String, dark: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(dark ? Color.warmIvory : Color.forestGreen)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(dark ? Color.forestGreen : Color.warmIvory)
            .clipShape(Capsule())
        }
    }

    private func completeOnboarding() {
        withAnimation(.easeInOut(duration: 0.5)) {
            appState.hasCompletedOnboarding = true
        }
    }
}

// MARK: - Logo Hero (Screen 1)
private struct BrightMapsOnboardingLogoHero: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(hex: "113B2C"))

            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .stroke(Color(hex: "B6E3C8").opacity(0.16 - Double(index) * 0.035), lineWidth: 1)
                    .frame(width: CGFloat(142 + index * 58), height: CGFloat(142 + index * 58))
                    .scaleEffect(pulse ? 1.04 : 0.96)
                    .animation(.easeInOut(duration: 2.2 + Double(index) * 0.25).repeatForever(autoreverses: true), value: pulse)
            }

            VStack(spacing: 18) {
                BrightMapsLogoMark(size: 116, glow: true)
                    .shadow(color: Color(hex: "52B788").opacity(0.28), radius: 24, x: 0, y: 10)

                HStack(spacing: 8) {
                    Label("shade", systemImage: "tree.fill")
                    Label("comfort", systemImage: "heart.fill")
                    Label("routes", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                }
                .font(.brightMicro.weight(.bold))
                .foregroundStyle(Color.warmIvory.opacity(0.82))
                .labelStyle(.titleAndIcon)
            }

            Path { path in
                path.move(to: CGPoint(x: 42, y: 224))
                path.addCurve(to: CGPoint(x: 238, y: 58), control1: CGPoint(x: 84, y: 118), control2: CGPoint(x: 176, y: 168))
                path.addCurve(to: CGPoint(x: 304, y: 82), control1: CGPoint(x: 258, y: 24), control2: CGPoint(x: 292, y: 44))
            }
            .trim(from: 0, to: pulse ? 1 : 0.58)
            .stroke(
                LinearGradient(colors: [Color(hex: "E76F51"), Color(hex: "D9B44A"), Color(hex: "52B788")], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
            )
            .opacity(0.8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .onAppear { pulse = true }
    }
}

// MARK: - Split Comparison View (Screen 1 hero)
/// Drag left/right to reveal the BrightMaps comfortable route vs the generic route.

private struct SplitComparisonView: View {
    @State private var animatedTemp: Int = 97
    @State private var dividerFraction: CGFloat = 0.5   // 0 = full left, 1 = full right
    @GestureState private var dragDelta: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let dividerX = w * dividerFraction + dragDelta

            ZStack {
                leftHalf(width: w, height: h)

                // BrightMaps side — clipped to the right of the drag handle
                rightHalf(width: w, height: h)
                    .clipShape(HalfRevealShape(splitX: dividerX))

                // Divider + drag handle
                ZStack {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: h)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 32, height: 32)
                        .shadow(color: .black.opacity(0.15), radius: 4, x: 0, y: 2)
                        .overlay(
                            HStack(spacing: 2) {
                                Image(systemName: "chevron.left").font(.brightNano.weight(.bold))
                                Image(systemName: "chevron.right").font(.brightNano.weight(.bold))
                            }
                            .foregroundStyle(Color.forestGreen)
                        )
                }
                .position(x: max(16, min(w - 16, dividerX)), y: h / 2)

                // Temperature comparison badge
                HStack(spacing: 12) {
                    TempBadge(temp: 97, label: "Other apps", color: Color(hex: "E76F51"))
                    Image(systemName: "arrow.right")
                        .font(.brightTiny.weight(.bold))
                        .foregroundStyle(Color.forestGreen)
                    TempBadge(temp: animatedTemp, label: "BrightMaps", color: Color(hex: "2D6A4F"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .position(x: w / 2, y: h * 0.80)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .gesture(
                DragGesture()
                    .updating($dragDelta) { val, state, _ in
                        state = val.translation.width
                    }
                    .onEnded { val in
                        withAnimation(BrightMapsTheme.Anim.spring) {
                            let newFrac = (dividerFraction * w + val.translation.width) / w
                            dividerFraction = max(0.1, min(0.9, newFrac))
                        }
                    }
            )
        }
        .task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            withAnimation(.easeInOut(duration: 1.4)) { animatedTemp = 84 }
        }
    }

    private func leftHalf(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color(hex: "D4C5A9")

            // Generic muted route
            Path { p in
                p.move(to: CGPoint(x: width * 0.1, y: height * 0.85))
                p.addCurve(
                    to: CGPoint(x: width * 0.48, y: height * 0.15),
                    control1: CGPoint(x: width * 0.15, y: height * 0.5),
                    control2: CGPoint(x: width * 0.35, y: height * 0.3)
                )
            }
            .stroke(Color(hex: "9E7C5A").opacity(0.8), style: StrokeStyle(lineWidth: 5, lineCap: .round))

            Text("Default route ☀️")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(hex: "8B6344"))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.7))
                .clipShape(Capsule())
                .position(x: width * 0.25, y: height * 0.12)
        }
    }

    private func rightHalf(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            // Map background with subtle teal tint
            LinearGradient(
                colors: [Color(hex: "1B4D3E").opacity(0.15), Color(hex: "52B788").opacity(0.08)],
                startPoint: .top, endPoint: .bottom
            )
            .background(Color(hex: "E8F5EE"))

            // Shaded zone wash
            Ellipse()
                .fill(Color(hex: "2D6A4F").opacity(0.12))
                .frame(width: width * 0.4, height: height * 0.5)
                .blur(radius: 18)
                .position(x: width * 0.75, y: height * 0.4)

            // Comfort route ribbon
            Path { p in
                p.move(to: CGPoint(x: width * 0.52, y: height * 0.85))
                p.addCurve(
                    to: CGPoint(x: width * 0.9, y: height * 0.15),
                    control1: CGPoint(x: width * 0.62, y: height * 0.55),
                    control2: CGPoint(x: width * 0.78, y: height * 0.3)
                )
            }
            .stroke(
                LinearGradient(
                    colors: [Color(hex: "E76F51"), Color(hex: "74C69D"), Color(hex: "2D6A4F")],
                    startPoint: .bottom, endPoint: .top
                ),
                style: StrokeStyle(lineWidth: 7, lineCap: .round)
            )

            Text("BrightMaps 🌿")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(hex: "1C3A2E"))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(hex: "D8F3DC").opacity(0.9))
                .clipShape(Capsule())
                .position(x: width * 0.75, y: height * 0.12)
        }
    }
}

private struct HalfRevealShape: Shape {
    var splitX: CGFloat
    var animatableData: CGFloat {
        get { splitX }
        set { splitX = newValue }
    }
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: splitX, y: rect.minY, width: rect.maxX - splitX, height: rect.height))
    }
}

private struct TempBadge: View {
    var temp: Int
    var label: String
    var color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(temp)°F")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.labelSecondary)
        }
    }
}

// MARK: - Canvas Awakening View (Screen 2 hero)

private struct CanvasAwakeningView: View {
    @State private var phase = false
    @State private var overlayOpacity = 0.0
    @State private var routeProgress: CGFloat = 0
    @State private var icon1 = false
    @State private var icon2 = false
    @State private var icon3 = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Dark map base
                Color(hex: "162A1F")
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                // Breathing shade overlay wash
                Ellipse()
                    .fill(Color(hex: "2D6A4F").opacity(overlayOpacity * 0.4))
                    .frame(width: w * 0.6, height: h * 0.55)
                    .blur(radius: 28)
                    .position(x: w * 0.4, y: h * 0.45)
                    .animation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true), value: phase)

                // Comfort route ribbon drawing in
                ComfortRouteAnimation(progress: routeProgress, width: w, height: h)

                // Ambient icons waking up
                HStack(spacing: 22) {
                    auraIcon("leaf.fill", color: Color(hex: "52B788"), visible: icon1)
                    auraIcon("sun.max.fill", color: Color(hex: "E9C46A"), visible: icon2)
                    auraIcon("wind", color: Color(hex: "74C69D"), visible: icon3)
                }
                .position(x: w / 2, y: h * 0.82)
            }
        }
        .onAppear {
            withAnimation(.easeIn(duration: 1.2)) { overlayOpacity = 1 }
            phase = true
            withAnimation(.easeInOut(duration: 1.5).delay(0.3)) { routeProgress = 1 }
            withAnimation(.spring(response: 0.4).delay(0.6)) { icon1 = true }
            withAnimation(.spring(response: 0.4).delay(0.9)) { icon2 = true }
            withAnimation(.spring(response: 0.4).delay(1.2)) { icon3 = true }
        }
    }

    private func auraIcon(_ name: String, color: Color, visible: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(color)
            .scaleEffect(visible ? 1 : 0.3)
            .opacity(visible ? 1 : 0)
    }
}

private struct ComfortRouteAnimation: View {
    var progress: CGFloat
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: width * 0.15, y: height * 0.78))
            p.addCurve(
                to: CGPoint(x: width * 0.85, y: height * 0.22),
                control1: CGPoint(x: width * 0.25, y: height * 0.45),
                control2: CGPoint(x: width * 0.65, y: height * 0.38)
            )
        }
        .trim(from: 0, to: progress)
        .stroke(
            LinearGradient(
                colors: [Color(hex: "E76F51"), Color(hex: "74C69D"), Color(hex: "2D6A4F")],
                startPoint: .bottom, endPoint: .top
            ),
            style: StrokeStyle(lineWidth: 6, lineCap: .round)
        )
        .animation(.easeInOut(duration: 1.5), value: progress)
    }
}

// MARK: - Personalization Screen (Screen 3)

private struct PersonalizationScreen: View {
    var onComplete: () -> Void

    @EnvironmentObject var appState: AppState

    @State private var selectedTime: String = "anytime"
    @State private var selectedPriorities: Set<WalkingPriority> = [.stayingCool, .denseTreeCanopy]
    @State private var selectedSkinType: FitzpatrickSkinType = .type3
    @State private var selectedAllergies: Set<AllergyType> = []

    private let walkTimes = [
        ("Morning", "sunrise.fill", "morning"),
        ("Midday", "sun.max.fill", "midday"),
        ("Evening", "sunset.fill", "evening"),
        ("Any time", "clock.fill", "anytime"),
    ]

    var body: some View {
        ZStack {
            Color.warmIvory.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Make it yours.")
                            .font(.system(size: 30, weight: .bold, design: .serif))
                            .foregroundStyle(Color(hex: "1C3A2E"))
                        Text("Tell us how you move so we can route smarter for you.")
                            .font(.brightBody)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    .padding(.top, 60)
                    .padding(.horizontal, Spacing.xl)

                    // Walking time
                    VStack(alignment: .leading, spacing: 12) {
                        Text("When do you usually walk?")
                            .font(.brightSubhead)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                            .padding(.horizontal, Spacing.xl)

                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 12
                        ) {
                            ForEach(walkTimes, id: \.2) { label, icon, value in
                                PreferenceCard(
                                    icon: icon,
                                    label: label,
                                    isSelected: selectedTime == value,
                                    accentColor: Color.forestGreen
                                ) { selectedTime = value }
                            }
                        }
                        .padding(.horizontal, Spacing.xl)
                    }

                    // Priorities
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("What matters most to you?")
                                .font(.brightSubhead)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.labelPrimary)
                            Text("Pick all that apply")
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                        }
                        .padding(.horizontal, Spacing.xl)

                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 12
                        ) {
                            ForEach(WalkingPriority.allCases) { priority in
                                PreferenceCard(
                                    icon: priority.icon,
                                    label: priority.displayName,
                                    isSelected: selectedPriorities.contains(priority),
                                    accentColor: priority.color
                                ) {
                                    if selectedPriorities.contains(priority) {
                                        selectedPriorities.remove(priority)
                                    } else {
                                        selectedPriorities.insert(priority)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Spacing.xl)
                    }

                    // Skin type (Part 4b — UV personal risk)
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your skin tone (optional)")
                                .font(.brightSubhead)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.labelPrimary)
                            Text("Personalizes UV exposure warnings")
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                        }
                        .padding(.horizontal, Spacing.xl)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(FitzpatrickSkinType.allCases) { type in
                                    Button {
                                        selectedSkinType = type
                                    } label: {
                                        VStack(spacing: 6) {
                                            Circle()
                                                .fill(type.swatchColor)
                                                .frame(width: 40, height: 40)
                                                .overlay(
                                                    Circle()
                                                        .stroke(selectedSkinType == type ? Color.forestGreen : type.borderColor, lineWidth: selectedSkinType == type ? 2.5 : 1)
                                                )
                                                .shadow(color: .black.opacity(0.1), radius: 3, x: 0, y: 1)
                                            Text(type.rawValue)
                                                .font(.brightMicro)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(selectedSkinType == type ? Color.forestGreen : Color.labelSecondary)
                                        }
                                        .scaleEffect(selectedSkinType == type ? 1.1 : 1.0)
                                        .animation(.spring(response: 0.25), value: selectedSkinType)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, Spacing.xl)
                            .padding(.vertical, 4)
                        }
                    }

                    // Allergy sensitivities (Part 4c)
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Any allergy sensitivities? (optional)")
                                .font(.brightSubhead)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.labelPrimary)
                            Text("We'll flag high-pollen stretches")
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                        }
                        .padding(.horizontal, Spacing.xl)

                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 10
                        ) {
                            ForEach(AllergyType.allCases) { allergyType in
                                let isSelected = selectedAllergies.contains(allergyType)
                                Button {
                                    if isSelected {
                                        selectedAllergies.remove(allergyType)
                                    } else {
                                        selectedAllergies.insert(allergyType)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: allergyType.icon)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(isSelected ? .white : allergyType.color)
                                            .frame(width: 28, height: 28)
                                            .background(isSelected ? allergyType.color : allergyType.color.opacity(0.12))
                                            .clipShape(Circle())
                                        Text(allergyType.displayName)
                                            .font(.brightCaption)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(isSelected ? allergyType.color : Color.labelPrimary)
                                            .minimumScaleFactor(0.8)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(isSelected ? allergyType.color.opacity(0.1) : Color.white.opacity(0.7))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(isSelected ? allergyType.color : Color.clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(ScalePressStyle(scale: 0.96))
                                .animation(.spring(response: 0.25), value: isSelected)
                            }
                        }
                        .padding(.horizontal, Spacing.xl)
                    }

                    // Safety disclaimer
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.orange)
                        Text("Always stay aware of your surroundings while navigating. Obey all traffic laws and signals.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.labelSecondary)
                    }
                    .padding(Spacing.md)
                    .background(Color.orange.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, Spacing.xl)

                    // CTA
                    Button(action: {
                        appState.skinType = selectedSkinType
                        appState.allergyTypes = selectedAllergies
                        appState.walkingPriorities = selectedPriorities
                        appState.walkingTimePreference = selectedTime
                        onComplete()
                    }) {
                        Text("Start walking smarter")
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
    }
}

private struct PreferenceCard: View {
    var icon: String
    var label: String
    var isSelected: Bool
    var accentColor: Color
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : accentColor)
                    .frame(width: 44, height: 44)
                    .background(isSelected ? accentColor : accentColor.opacity(0.12))
                    .clipShape(Circle())

                Text(label)
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(isSelected ? accentColor : Color.labelPrimary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 90)
            .background(isSelected ? accentColor.opacity(0.08) : Color.white.opacity(0.7))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? accentColor : Color.clear, lineWidth: 1.5)
            )
            .shadow(color: .black.opacity(0.04), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(ScalePressStyle(scale: 0.95))
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: isSelected)
    }
}

// MARK: - Location Permission Pre-Screen

private struct LocationPermissionScreen: View {
    var onAllow: () -> Void

    @State private var iconScale: CGFloat = 0.6
    @State private var iconOpacity: Double = 0

    var body: some View {
        ZStack {
            Color(hex: "0F2419").ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // Animated location pin
                ZStack {
                    Circle()
                        .fill(Color.forestGreen.opacity(0.15))
                        .frame(width: 140, height: 140)
                    Circle()
                        .fill(Color.forestGreen.opacity(0.25))
                        .frame(width: 100, height: 100)
                    Image(systemName: "location.fill")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(Color.forestGreen)
                        .scaleEffect(iconScale)
                        .opacity(iconOpacity)
                }

                VStack(spacing: Spacing.sm) {
                    Text("One thing before you go.")
                        .font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundStyle(Color.warmIvory)
                        .multilineTextAlignment(.center)

                    Text("BrightMaps needs your location to find shaded routes near you. We never store or share it.")
                        .font(.brightBody)
                        .foregroundStyle(Color.warmIvory.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xl)

                Spacer()

                // Apple Guideline 5.1.1(iv): a custom pre-permission screen
                // must use neutral forward-navigation wording ("Continue"),
                // never a word that implies granting the permission itself
                // ("Allow"/"Enable"), and must not offer an exit/skip button
                // — the user should always proceed to the real system
                // prompt after this message, where "Don't Allow" is Apple's
                // own control, not ours to pre-empt.
                Button(action: onAllow) {
                    HStack(spacing: 8) {
                        Text("Continue")
                            .font(.brightSubhead.weight(.semibold))
                        Image(systemName: "arrow.right")
                            .font(.brightCaption.weight(.semibold))
                    }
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
        .onAppear {
            withAnimation(BrightMapsTheme.Anim.reveal.delay(0.3)) {
                iconScale = 1
                iconOpacity = 1
            }
        }
    }
}

#Preview {
    OnboardingView()
        .environmentObject(AppState())
        .environmentObject(LocationManager())
}
