import SwiftUI

// MARK: - ProfilePanelView
// Accessible from the top-right profile button on the map.
// Shows: account, quick locations (home/work/school), saved routes/places, settings.
struct ProfilePanelView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var showAccount = false
    @State private var showFavorites = false
    @State private var editingLocation: QuickLocationType? = nil
    @State private var locationInput = ""
    @State private var appeared = false

    enum QuickLocationType: String, CaseIterable, Identifiable {
        case home = "home", work = "work", school = "school"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home:   return "house.fill"
            case .work:   return "briefcase.fill"
            case .school: return "graduationcap.fill"
            }
        }
        var color: Color {
            switch self {
            case .home:   return Color.forestGreen
            case .work:   return Color.skyBlue
            case .school: return Color.brightAmber
            }
        }
        var storageKey: String { "quickLocation_\(rawValue)" }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color.canopyGreen.opacity(0.96), Color.forestGreen.opacity(0.72), Color.glassMist],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        // MARK: Account card
                        accountCard
                            .padding(.top, 8)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 14)

                        profileStatsStrip
                            .padding(.horizontal, Spacing.md)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 14)

                        if FeatureGate.isEnabled(.savedLocations) {
                            // MARK: Quick Locations
                            VStack(alignment: .leading, spacing: 0) {
                                sectionLabel("QUICK LOCATIONS")
                                ForEach(QuickLocationType.allCases) { locType in
                                    quickLocationRow(locType)
                                    if locType != .school {
                                        Divider().padding(.leading, 52)
                                    }
                                }
                            }
                            .brightGlass(cornerRadius: 24, tint: .aquaBlue, depth: 0.08, borderOpacity: 0.40)
                            .padding(.horizontal, Spacing.md)
                        }

                        if FeatureGate.isEnabled(.savedRoutes) {
                            // MARK: Saved
                            VStack(alignment: .leading, spacing: 0) {
                                sectionLabel("SAVED")
                                savedRow(icon: "heart.fill", label: "Saved Routes & Places", color: .dangerRed) {
                                    showFavorites = true
                                }
                            }
                            .brightGlass(cornerRadius: 24, tint: .signalRed, depth: 0.07, borderOpacity: 0.36)
                            .padding(.horizontal, Spacing.md)
                        }

                        // MARK: Settings
                        VStack(alignment: .leading, spacing: 0) {
                            sectionLabel("APP")
                            savedRow(icon: "gearshape.fill", label: "Settings", color: .labelSecondary) {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    appState.activeSheet = .settings
                                }
                            }
                        }
                        .brightGlass(cornerRadius: 24, tint: .pulseBlue, depth: 0.07, borderOpacity: 0.34)
                        .padding(.horizontal, Spacing.md)

                        Spacer(minLength: 40)
                    }
                    .animation(.spring(response: 0.48, dampingFraction: 0.84), value: appeared)
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.labelTertiary)
                            .font(.system(size: 22))
                    }
                }
            }
        }
        .sheet(isPresented: $showAccount) {
            AccountView().environmentObject(appState)
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesView().environmentObject(appState)
        }
        .onAppear { appeared = true }
        .alert("Set \(editingLocation?.rawValue.capitalized ?? "")", isPresented: Binding(
            get: { editingLocation != nil },
            set: { if !$0 { editingLocation = nil } }
        )) {
            TextField("Address or place name", text: $locationInput)
            Button("Save") {
                if let loc = editingLocation {
                    UserDefaults.standard.set(locationInput, forKey: loc.storageKey)
                }
                editingLocation = nil
                locationInput = ""
            }
            Button("Cancel", role: .cancel) {
                editingLocation = nil
                locationInput = ""
            }
        }
    }

    // MARK: - Account card
    private var accountCard: some View {
        Button { showAccount = true } label: {
            HStack(spacing: 14) {
                // Avatar
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 56, height: 56)
                    if appState.isSignedIn {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        BrightMapsLogoMark(size: 44, glow: false)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.isSignedIn
                         ? (appState.userName.isEmpty ? appState.userEmail : appState.userName)
                         : "Sign In to BrightMaps")
                        .font(.brightSubhead)
                        .fontWeight(.black)
                        .foregroundStyle(.white)
                    Text(appState.isSignedIn
                         ? "Tap to manage account"
                         : "Save routes, places & more")
                        .font(.brightCaption)
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.62))
            }
            .padding(14)
            .brightGlass(cornerRadius: 22, tint: .canopyGreen, depth: 0.24, borderOpacity: 0.52)
            .padding(.horizontal, Spacing.md)
        }
        .buttonStyle(.plain)
    }

    private var profileStatsStrip: some View {
        HStack(spacing: 10) {
            profileStat(title: "Weather", value: "\(Int(appState.weatherData.tempF.rounded()))°", tint: appState.weatherData.weatherIconColor)
            profileStat(title: "AQI", value: appState.weatherData.aqiLabel, tint: appState.weatherData.aqiColor)
            profileStat(title: "UV", value: "\(Int(appState.weatherData.uvIndex))", tint: .uvOrange)
        }
        .padding(12)
        .brightGlass(cornerRadius: 24, tint: .canopyGreen, depth: 0.20, borderOpacity: 0.46)
    }

    private func profileStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.brightNano.weight(.bold))
                .tracking(1)
                .foregroundStyle(Color.white.opacity(0.62))
            Text(value)
                .font(.brightSubhead.weight(.bold))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .leading) {
            Capsule()
                .fill(tint)
                .frame(width: 3)
                .padding(.vertical, 8)
                .padding(.leading, 4)
        }
    }

    // MARK: - Quick location row
    private func quickLocationRow(_ locType: QuickLocationType) -> some View {
        let saved = UserDefaults.standard.string(forKey: locType.storageKey) ?? ""
        return HStack(spacing: 14) {
            Image(systemName: locType.icon)
                .foregroundStyle(locType.color)
                .font(.system(size: 15))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(locType.rawValue.capitalized)
                    .font(.brightCaption).fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
                Text(saved.isEmpty ? "Not set — tap to add" : saved)
                    .font(.brightMicro)
                    .foregroundStyle(saved.isEmpty ? Color.labelTertiary : Color.labelSecondary)
            }
            Spacer()
            HStack(spacing: 8) {
                if !saved.isEmpty {
                    // Navigate button
                    Button {
                        dismiss()
                        appState.pendingSearchQuery = saved
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            appState.screenState = .search
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                            .foregroundStyle(Color.forestGreen)
                            .font(.system(size: 22))
                    }
                    .buttonStyle(.plain)
                }
                // Edit button
                Button {
                    locationInput = saved
                    editingLocation = locType
                } label: {
                    Image(systemName: "pencil.circle.fill")
                        .foregroundStyle(Color.labelTertiary)
                        .font(.system(size: 22))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
    }

    // MARK: - Saved row
    private func savedRow(icon: String, label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .font(.system(size: 15))
                    .frame(width: 28)
                Text(label)
                    .font(.brightCaption).fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.labelTertiary)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 14)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section label
    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(Color.white.opacity(0.78))
            .padding(.horizontal, Spacing.md)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    // MARK: - Helpers
    private var initials: String {
        let name = appState.userName.isEmpty ? appState.userEmail : appState.userName
        let words = name.split(separator: " ").prefix(2)
        if words.isEmpty { return "BM" }
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

#Preview {
    ProfilePanelView()
        .environmentObject(AppState())
}
