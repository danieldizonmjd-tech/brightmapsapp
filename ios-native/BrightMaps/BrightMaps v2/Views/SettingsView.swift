import SwiftUI
import StoreKit
import UIKit

#if DEBUG
private enum DebugTierSelection: String, CaseIterable, Identifiable {
    case storeKit
    case free
    case paid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .storeKit: return "StoreKit"
        case .free: return "Force Free"
        case .paid: return "Force Paid"
        }
    }

    static var current: DebugTierSelection {
        switch TierManager.developerOverride {
        case .free: return .free
        case .paid: return .paid
        case nil: return .storeKit
        }
    }

    var tierOverride: UserTier? {
        switch self {
        case .storeKit: return nil
        case .free: return .free
        case .paid: return .paid
        }
    }
}
#endif

// MARK: - SettingsView
struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var preferences: UserPreferences
    @Environment(\.dismiss) var dismiss
    @ObservedObject private var purchaseManager = PurchaseManager.shared

    @AppStorage("homeCitySlug")     private var homeCitySlug: String = "atlanta"
    @AppStorage("homeCityWarmingEnabled") private var homeCityWarmingEnabled: Bool = false

    @State private var showAccount: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showComfortProfile: Bool = false
    @State private var showSubscriptionManagement: Bool = false
    @State private var showHealthEdit: Bool = false
    @State private var isConnectingHealthKit: Bool = false
    @State private var isDeletingAccount: Bool = false
    @State private var showDeleteError: Bool = false
    @State private var isWarmingHomeCity: Bool = false
    @State private var homeCityWarmingError: String?
    #if DEBUG
    @State private var debugTierSelection: DebugTierSelection = .current
    @State private var simulateTimeEnabled: Bool = LocalDebugConfig.simulatedDate != nil
    @State private var simulatedTimeValue: Date = LocalDebugConfig.simulatedDate ?? Date()
    #endif

    private var displayInitials: String {
        let name = appState.userName.isEmpty ? appState.userEmail : appState.userName
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    private var selectedHomeCity: VerifiedShadeCity {
        VerifiedShadeCity.city(for: homeCitySlug) ?? VerifiedShadeCity.all[0]
    }

    private var accountTitle: String {
        appState.isSignedIn
            ? (appState.userName.isEmpty ? appState.userEmail : appState.userName)
            : "Sign in or create account"
    }

    private var accountSubtitle: String {
        appState.isSignedIn
            ? "Manage account & favorites"
            : "Sync favorites, saved places, and account features"
    }

    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                // MARK: Profile
                Section {
                    Button { showAccount = true } label: {
                        HStack(spacing: 14) {
                            if appState.isSignedIn {
                                Circle()
                                    .fill(Color.forestGreen)
                                    .frame(width: 52, height: 52)
                                    .overlay(
                                        Image(systemName: "person.crop.circle.fill")
                                            .font(.system(size: 28, weight: .semibold))
                                            .foregroundStyle(Color.warmIvory)
                                    )
                            } else {
                                Circle()
                                    .fill(Color.forestGreen.opacity(0.12))
                                    .frame(width: 52, height: 52)
                                    .overlay(
                                        Image(systemName: "person.crop.circle.badge.plus")
                                            .font(.system(size: 24, weight: .semibold))
                                            .foregroundStyle(Color.forestGreen)
                                    )
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(accountTitle)
                                    .font(.brightSubhead).foregroundStyle(Color.labelPrimary)
                                Text(accountSubtitle)
                                    .font(.brightCaption).foregroundStyle(Color.labelSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.labelTertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                } header: {
                    sectionHeader("Account")
                }

                // MARK: Subscription
                Section {
                    Button {
                        showSubscriptionManagement = true
                    } label: {
                        HStack {
                            Label("Manage Subscription", systemImage: "creditcard.fill")
                                .foregroundStyle(Color.labelPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                } header: {
                    sectionHeader("Subscription")
                } footer: {
                    Text("Open your Apple ID subscriptions to change or cancel BrightMaps Pro.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelTertiary)
                }

                // MARK: Home City
                Section {
                    Picker("Home City", selection: $homeCitySlug) {
                        ForEach(VerifiedShadeCity.all) { city in
                            Text(city.name).tag(city.slug)
                        }
                    }
                    .tint(Color.forestGreen)
                    .onChange(of: homeCitySlug) { _, newSlug in
                        if homeCityWarmingEnabled {
                            triggerHomeCityWarming(citySlug: newSlug)
                        }
                    }

                    if !FeatureGate.shadeRouting {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.proAccent)
                            Text("Picking a city here is for reference only — it doesn't change your routes. Actually routing you through shade requires BrightMaps Pro, in every city.")
                                .font(.brightCaption)
                                .foregroundStyle(Color.labelSecondary)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                    }

                    VerifiedShadeCoveragePreview(city: selectedHomeCity)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 16))

                    ShadeCoverageComparisonView()
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))

                    if FeatureGate.homeCityWarming {
                        Toggle(isOn: $homeCityWarmingEnabled) {
                            HStack(spacing: 8) {
                                Image(systemName: isWarmingHomeCity ? "hourglass" : "bolt.fill")
                                    .foregroundStyle(Color.forestGreen)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Enable shade-optimized routing in \(selectedHomeCity.name)")
                                        .font(.brightBody)
                                        .foregroundStyle(Color.labelPrimary)
                                    Text(isWarmingHomeCity ? "Loading real shade-optimized routing…" : "Real shade-optimized routing, not just labeled Google routes")
                                        .font(.brightCaption)
                                        .foregroundStyle(Color.labelSecondary)
                                }
                            }
                        }
                        .tint(Color.forestGreen)
                        .onChange(of: homeCityWarmingEnabled) { _, enabled in
                            if enabled {
                                triggerHomeCityWarming(citySlug: homeCitySlug)
                            }
                        }
                        if let homeCityWarmingError {
                            Text(homeCityWarmingError)
                                .font(.brightCaption)
                                .foregroundStyle(.red)
                        }
                    } else {
                        Button {
                            PaywallCoordinator.shared.present()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.fill")
                                    .foregroundStyle(Color.labelTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Enable shade-optimized routing in your home city")
                                        .font(.brightBody)
                                        .foregroundStyle(Color.labelPrimary)
                                    Text("Pro: real shade-optimized routing, not just labeled Google routes")
                                        .font(.brightCaption)
                                        .foregroundStyle(Color.labelSecondary)
                                }
                                Spacer()
                                Text("PRO")
                                    .font(.brightNano.weight(.semibold))
                                    .foregroundStyle(Color.proAccent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    sectionHeader("Home City")
                } footer: {
                    Text("Explore is available only in these 25 launch cities. Shade estimates use tree-canopy datasets; some cities also include modeled building shadows. Coverage is verified inside the green border for the selected city.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelTertiary)
                }

                // MARK: Routing Preferences
                if appState.isSignedIn && FeatureGate.isEnabled(.comfortPreferences) {
                    Section {
                        Button {
                            if FeatureGate.isEnabled(.comfortProfile) {
                                showComfortProfile = true
                            } else {
                                PaywallCoordinator.shared.present()
                            }
                        } label: {
                            HStack {
                                Label("Comfort Profile", systemImage: "slider.horizontal.3")
                                Spacer()
                                if FeatureGate.isEnabled(.comfortProfile) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.labelTertiary)
                                } else {
                                    HStack(spacing: 5) {
                                        Image(systemName: "lock.fill")
                                        Text("Pro")
                                    }
                                    .font(.brightCaption.weight(.bold))
                                    .foregroundStyle(Color(hex: "#D4A843"))
                                }
                            }
                        }
                        .foregroundStyle(Color.labelPrimary)
                    } header: {
                        sectionHeader("Routing Preferences")
                    }
                }

                if appState.isSignedIn {
                    Section {
                        Button {
                            connectHealthData()
                        } label: {
                            HStack {
                                Label("Health & body data", systemImage: "heart.text.square.fill")
                                    .foregroundStyle(Color.labelPrimary)
                                Spacer()
                                if isConnectingHealthKit {
                                    ProgressView()
                                } else {
                                    Text(preferences.healthKitAuthorized ? "Connected" : "Connect")
                                        .font(.brightCaption.weight(.semibold))
                                        .foregroundStyle(preferences.healthKitAuthorized ? Color.forestGreen : Color.labelSecondary)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.labelTertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isConnectingHealthKit)
                    } header: {
                        sectionHeader("Health Profile")
                    } footer: {
                        if FeatureGate.healthKitIntegration {
                            Text(preferences.healthKitAuthorized
                                ? "Connected to Apple Health. Weight, height, and age stay in sync automatically."
                                : "Connects directly to Apple Health for weight, height, and age. Nothing is shared.")
                                .font(.brightCaption)
                                .foregroundStyle(Color.labelTertiary)
                        } else {
                            Text("Enter values manually on Free, or upgrade to Pro to connect directly to Apple Health.")
                                .font(.brightCaption)
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }
                }

                // MARK: Account
                if appState.isSignedIn {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            HStack {
                                Image(systemName: "person.crop.circle.badge.minus")
                                    .foregroundStyle(.red)
                                Text("Delete Account")
                                    .foregroundStyle(.red)
                            }
                        }
                    } header: {
                        sectionHeader("Danger Zone")
                    } footer: {
                        Text("Deleting your account permanently removes all your data from BrightMaps servers.")
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelTertiary)
                    }
                }

                #if DEBUG
                Section {
                    HStack {
                        Text("Build")
                        Spacer()
                        Text("Debug")
                            .foregroundStyle(Color.forestGreen)
                            .fontWeight(.semibold)
                    }

                    HStack {
                        Text("Effective Tier")
                        Spacer()
                        Text(TierManager.shared.headerValue.uppercased())
                            .foregroundStyle(TierManager.shared.isPaid ? Color.forestGreen : Color.orange)
                            .fontWeight(.semibold)
                    }

                    HStack {
                        Text("Purchase State")
                        Spacer()
                        Text(purchaseManager.isPro ? "PRO" : "FREE")
                            .foregroundStyle(purchaseManager.isPro ? Color.forestGreen : Color.orange)
                            .fontWeight(.semibold)
                    }

                    HStack {
                        Text("Local Override")
                        Spacer()
                        Text(LocalDebugConfig.forcedUserTier?.rawValue.uppercased() ?? "STOREKIT")
                            .foregroundStyle(Color.labelSecondary)
                    }

                    Picker("Tier Override", selection: $debugTierSelection) {
                        ForEach(DebugTierSelection.allCases) { selection in
                            Text(selection.title).tag(selection)
                        }
                    }
                    .onChange(of: debugTierSelection) { _, selection in
                        applyDebugTierSelection(selection)
                    }

                    Toggle("Simulate Time", isOn: $simulateTimeEnabled)
                        .onChange(of: simulateTimeEnabled) { _, enabled in
                            LocalDebugConfig.simulatedDate = enabled ? simulatedTimeValue : nil
                        }

                    if simulateTimeEnabled {
                        DatePicker(
                            "Simulated Time",
                            selection: $simulatedTimeValue,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .onChange(of: simulatedTimeValue) { _, newValue in
                            LocalDebugConfig.simulatedDate = newValue
                        }
                    }

                } header: {
                    sectionHeader("Developer")
                } footer: {
                    Text("Use this to test free and paid feature behavior, and day/night shade behavior at a simulated time, in Debug builds.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelTertiary)
                }
                #endif

                // MARK: About
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersionLabel)
                            .foregroundStyle(Color.labelSecondary)
                    }

                    Link(destination: URL(string: "https://brightmaps.app/privacy")!) {
                        HStack {
                            Text("Privacy Policy")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }

                    Link(destination: URL(string: "https://brightmaps.app/terms")!) {
                        HStack {
                            Text("Terms of Use")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }

                    Link(destination: URL(string: "mailto:feedback@brightmaps.app")!) {
                        Text("Send Feedback")
                    }

                    Button {
                        preferences.hasCompletedTooltipTour = false
                        preferences.save()
                        UserDefaults.standard.set(false, forKey: "hasCompletedTooltourOnboarding")
                        NotificationCenter.default.post(name: .brightMapsReplayTooltipTour, object: nil)
                    } label: {
                        HStack {
                            Text("Replay tutorial")
                            Spacer()
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.labelTertiary)
                        }
                    }
                    .foregroundStyle(Color.labelPrimary)
                } header: {
                    sectionHeader("About")
                } footer: {
                    Text("Maps © Google. Map data © OpenStreetMap contributors (ODbL). Routing powered by OSRM.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.forestGreen)
                }
            }
            .sheet(isPresented: $showAccount) {
                AccountView().environmentObject(appState)
            }
            .sheet(isPresented: $showSubscriptionManagement) {
                SubscriptionManagementView()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showHealthEdit) {
                HealthEditView()
                    .environmentObject(preferences)
            }
            .fullScreenCover(isPresented: $showComfortProfile) {
                ComfortProfileFlow().environmentObject(appState)
            }
            .confirmationDialog(
                "Delete Account",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete Account", role: .destructive) {
                    Task { await deleteAccount() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete your BrightMaps account and all associated data. If you have BrightMaps Pro, Apple billing continues until cancelled in your Apple ID subscriptions. This cannot be undone.")
            }
            .alert("Deletion failed", isPresented: $showDeleteError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("We couldn't delete your account. Please try again or contact support@brightmaps.app.")
            }
        }
    }

    #if DEBUG
    @MainActor
    private func applyDebugTierSelection(_ selection: DebugTierSelection) {
        TierManager.developerOverride = selection.tierOverride

        switch selection {
        case .storeKit:
            Task { await PurchaseManager.shared.updateProStatus() }
        case .free:
            PurchaseManager.shared.isPro = false
            PurchaseManager.shared.isGuest = true
            Task { await TierManager.shared.refreshTier() }
        case .paid:
            PurchaseManager.shared.isPro = true
            PurchaseManager.shared.isGuest = false
            Task { await TierManager.shared.refreshTier() }
        }
    }
    #endif

    private func connectHealthData() {
        #if DEBUG
        print("[ShadeDebug] connectHealthData healthKitIntegration=\(FeatureGate.healthKitIntegration) isPaid=\(TierManager.shared.isPaid) developerOverride=\(String(describing: TierManager.developerOverride))")
        #endif
        guard FeatureGate.healthKitIntegration else {
            showHealthEdit = true
            return
        }
        guard !isConnectingHealthKit else { return }
        isConnectingHealthKit = true
        Task {
            let authorized = await BrightMapsHealthStore.shared.requestAuthorizationFromWidgetPicker()
            if authorized {
                async let weightKg = BrightMapsHealthStore.shared.readBodyMassKg()
                async let heightCm = BrightMapsHealthStore.shared.readHeightCm()
                let (kg, cm) = await (weightKg, heightCm)
                let dob = BrightMapsHealthStore.shared.readDateOfBirth()
                await MainActor.run {
                    if let kg, kg > 0 { preferences.weightLbs = kg * 2.20462 }
                    if let cm, cm > 0 { preferences.heightInches = cm / 2.54 }
                    if let birthDate = dob.flatMap(Calendar.current.date(from:)) {
                        let age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? preferences.ageYears
                        preferences.ageYears = max(1, age)
                    }
                }
            }
            await MainActor.run {
                preferences.healthKitAuthorized = authorized
                isConnectingHealthKit = false
            }
        }
    }

    @MainActor
    private func deleteAccount() async {
        guard !isDeletingAccount else { return }
        isDeletingAccount = true
        defer { isDeletingAccount = false }

        // Delete server-side first. Only clear local state if the account is
        // actually gone — otherwise the user keeps a working session.
        let token = appState.sessionToken
        if !token.isEmpty {
            do {
                try await BrightMapsAPI.deleteAccount(token: token)
            } catch {
                showDeleteError = true
                return
            }
        }

        UserDefaults.standard.removeObject(forKey: "homeCitySlug")
        appState.signOut()  // revokes session, clears Keychain, resets Pro state
        appState.savedPlaces = []
        appState.recentSearches = []
        dismiss()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.brightMicro)
            .tracking(1.2)
            .foregroundStyle(Color.labelSecondary)
    }

    private func triggerHomeCityWarming(citySlug: String) {
        guard FeatureGate.homeCityWarming else { return }
        homeCityWarmingError = nil
        isWarmingHomeCity = true
        Task {
            do {
                try await BrightMapsAPI.warmHomeCity(citySlug: citySlug)
            } catch {
                homeCityWarmingError = "Couldn't warm shade-optimized routing right now — it'll still work, just slightly slower on your first route."
            }
            isWarmingHomeCity = false
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppState())
}
