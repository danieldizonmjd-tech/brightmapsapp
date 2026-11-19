import SwiftUI

// MARK: - SettingsView
struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss

    @AppStorage("defaultRouteType") private var defaultRouteType: String = RouteType.greenest.rawValue
    @AppStorage("preferShade")      private var preferShade: Bool = true
    @AppStorage("avoidHighNoise")   private var avoidHighNoise: Bool = false
    @AppStorage("avoidHills")       private var avoidHills: Bool = false
    @AppStorage("useDarkMap")       private var useDarkMap: Bool = false
    @AppStorage("useImperial")      private var useImperial: Bool = true
    @AppStorage("navAlerts")        private var navAlerts: Bool = true
    @AppStorage("envAlerts")        private var envAlerts: Bool = false

    var body: some View {
        NavigationStack {
            List {
                // MARK: Profile
                Section {
                    HStack(spacing: 14) {
                        Circle()
                            .fill(Color.forestGreen)
                            .frame(width: 52, height: 52)
                            .overlay(
                                Text("IB")
                                    .font(.brightSubhead)
                                    .fontWeight(.bold)
                                    .foregroundStyle(Color.warmIvory)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Ilyess")
                                .font(.brightSubhead)
                                .foregroundStyle(Color.labelPrimary)
                            Button("Edit profile") {}
                                .font(.brightCaption)
                                .foregroundStyle(Color.brightAmber)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    sectionHeader("Profile")
                }

                // MARK: Routing Preferences
                Section {
                    Picker("Default Route", selection: $defaultRouteType) {
                        ForEach(RouteType.allCases, id: \.rawValue) { type in
                            Text(type.displayName).tag(type.rawValue)
                        }
                    }
                    .tint(Color.forestGreen)

                    Toggle("Prefer Shaded Paths", isOn: $preferShade)
                        .tint(Color.forestGreen)

                    Toggle("Avoid High Noise Areas", isOn: $avoidHighNoise)
                        .tint(Color.forestGreen)

                    Toggle("Avoid Steep Hills", isOn: $avoidHills)
                        .tint(Color.forestGreen)
                } header: {
                    sectionHeader("Routing Preferences")
                }

                // MARK: Map
                Section {
                    Toggle("Dark Map Mode", isOn: $useDarkMap)
                        .tint(Color.forestGreen)
                        .onChange(of: useDarkMap) { _, dark in
                            appState.mapStyleJSON = dark ? MapStyle.custom : MapStyle.custom
                        }

                    Picker("Units", selection: $useImperial) {
                        Text("Imperial (mi, ft)").tag(true)
                        Text("Metric (km, m)").tag(false)
                    }
                    .tint(Color.forestGreen)
                } header: {
                    sectionHeader("Map")
                }

                // MARK: Notifications
                Section {
                    Toggle("Navigation Alerts", isOn: $navAlerts)
                        .tint(Color.forestGreen)
                    Toggle("Environmental Alerts", isOn: $envAlerts)
                        .tint(Color.forestGreen)
                } header: {
                    sectionHeader("Notifications")
                }

                // MARK: About
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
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
                } header: {
                    sectionHeader("About")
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
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.brightMicro)
            .tracking(1.2)
            .foregroundStyle(Color.labelSecondary)
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppState())
}
