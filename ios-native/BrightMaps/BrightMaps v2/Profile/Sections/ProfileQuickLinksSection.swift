import SwiftUI
import StoreKit
import UIKit

@MainActor
enum AppStoreSubscriptionSettings {
    static func open() async -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first {
            do {
                try await AppStore.showManageSubscriptions(in: scene)
                return true
            } catch {
                return false
            }
        }
        return false
    }
}

struct ProfileQuickLinksSection: View {
    @EnvironmentObject var preferences: UserPreferences
    @EnvironmentObject var appState: AppState

    @State private var showSignOutConfirm = false
    @State private var showHealthEdit = false
    @State private var showSettings = false
    @State private var showAccount = false
    @State private var showSubscriptionManagement = false
    @State private var subscriptionError: String?

    var body: some View {
        VStack(spacing: 0) {
            ProfileSectionHeader(title: "Account")

            ProfileRowView(
                icon: "gearshape.fill",
                iconBg: Color.bmGreenLight,
                iconColor: Color.bmGreen,
                label: "Settings",
                value: nil
            )
            .onTapGesture { showSettings = true }

            if appState.isSignedIn {
                ProfileRowView(
                    icon: "heart.fill",
                    iconBg: Color(hex: "#fdf0f0"),
                    iconColor: Color.bmDanger,
                    label: "Health & body data",
                    value: preferences.healthKitAuthorized && FeatureGate.healthKitIntegration
                        ? "HealthKit connected"
                        : "Manual profile"
                )
                .onTapGesture { showHealthEdit = true }
            } else {
                ProfileRowView(
                    icon: "heart.fill",
                    iconBg: Color(hex: "#fdf0f0"),
                    iconColor: Color.bmDanger,
                    label: "Health & preferences",
                    value: "Account required"
                )
                .onTapGesture { showAccount = true }
            }

            if appState.isSignedIn {
                ProfileRowView(
                    icon: "creditcard.fill",
                    iconBg: Color.bmGreenLight,
                    iconColor: Color.bmGreen,
                    label: "Manage subscription",
                    value: "App Store"
                )
                .onTapGesture {
                    showSubscriptionManagement = true
                }
            }

            if appState.isSignedIn {
                ProfileInfoRowView(
                    icon: "apple.logo",
                    iconBg: Color.black.opacity(0.08),
                    iconColor: Color.black,
                    label: "Apple ID",
                    value: appState.authProvider.lowercased() == "apple" || !appState.appleUserID.isEmpty
                        ? "Connected"
                        : "Signed in"
                )
            }

            Button {
                if appState.isSignedIn {
                    showSignOutConfirm = true
                } else {
                    showAccount = true
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(appState.isSignedIn ? Color(hex: "#fdf0f0") : Color.bmGreenLight)
                            .frame(width: 32, height: 32)
                        Image(systemName: appState.isSignedIn ? "rectangle.portrait.and.arrow.right" : "person.crop.circle.badge.plus")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(appState.isSignedIn ? Color.bmDanger : Color.bmGreen)
                    }
                    Text(appState.isSignedIn ? "Sign out" : "Sign in")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(appState.isSignedIn ? Color.bmDanger : Color.bmGreen)
                    Spacer()
                    if !appState.isSignedIn {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.bmBorder)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.cardBackground)
            }
            .buttonStyle(.plain)
            .confirmationDialog("Sign out of BrightMaps?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    appState.signOut()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .sheet(isPresented: $showHealthEdit) {
            HealthEditView()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(appState)
        }
        .sheet(isPresented: $showAccount) {
            AccountView()
                .environmentObject(appState)
        }
        .sheet(isPresented: $showSubscriptionManagement) {
            SubscriptionManagementView()
                .environmentObject(appState)
        }
        .alert("Subscription settings unavailable", isPresented: Binding(
            get: { subscriptionError != nil },
            set: { if !$0 { subscriptionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(subscriptionError ?? "Please try again from the App Store.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .brightMapsDidSignOut)) { _ in
            showSignOutConfirm = false
            showHealthEdit = false
            showSettings = false
            showAccount = false
            showSubscriptionManagement = false
        }
        .padding(.bottom, 40)
    }
}

struct ProfileRowView: View {
    let icon: String
    let iconBg: Color
    let iconColor: Color
    let label: String
    let value: String?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconBg)
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconColor)
            }
            Text(label)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.bmText)
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.bmBorder)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.bmBorder).frame(height: 0.5)
        }
    }
}

struct ProfileInfoRowView: View {
    let icon: String
    let iconBg: Color
    let iconColor: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconBg)
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconColor)
            }
            Text(label)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.bmText)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.bmTextSecond)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.bmBorder).frame(height: 0.5)
        }
    }
}

struct ProfileSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(Color.bmTextSecond)
            .tracking(0.8)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 6)
    }
}

struct HealthEditView: View {
    @EnvironmentObject var preferences: UserPreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Used locally for calorie and hydration estimates. Never shared.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.bmTextSecond)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)

                    VStack(spacing: 0) {
                        HealthFieldRow(label: "Weight") {
                            HStack(spacing: 10) {
                                Stepper("", value: $preferences.weightLbs, in: 80...400, step: 5).labelsHidden()
                                Text("\(Int(preferences.weightLbs)) lbs")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.bmText)
                                    .frame(width: 64, alignment: .trailing)
                            }
                        }
                        HealthFieldRow(label: "Height") {
                            HStack(spacing: 10) {
                                Stepper("", value: $preferences.heightInches, in: 48...96, step: 1).labelsHidden()
                                Text("\(Int(preferences.heightInches / 12))'\(Int(preferences.heightInches) % 12)\"")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.bmText)
                                    .frame(width: 64, alignment: .trailing)
                            }
                        }
                        HealthFieldRow(label: "Age") {
                            HStack(spacing: 10) {
                                Stepper("", value: $preferences.ageYears, in: 13...99, step: 1).labelsHidden()
                                Text("\(preferences.ageYears) yrs")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.bmText)
                                    .frame(width: 64, alignment: .trailing)
                            }
                        }
                        HealthFieldRow(label: "Sex", isLast: true) {
                            Picker("", selection: $preferences.biologicalSex) {
                                ForEach(UserPreferences.BiologicalSex.allCases, id: \.self) {
                                    Text($0.label).tag($0)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Color.bmGreen)
                        }
                    }
                    .background(Color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.bmBorder, lineWidth: 0.5))
                    .padding(.horizontal, 20)

                    HStack(spacing: 10) {
                        Image(systemName: preferences.healthKitAuthorized ? "heart.fill" : "heart")
                            .foregroundStyle(preferences.healthKitAuthorized ? Color.bmGreen : Color.bmDanger)
                        Text(preferences.healthKitAuthorized ? "HealthKit connected" : "Enable from nav widget picker")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.bmText)
                        Spacer()
                        if preferences.healthKitAuthorized {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.bmGreen)
                        } else {
                            Image(systemName: "lock.open").foregroundStyle(Color.bmTextSecond)
                        }
                    }
                    .padding(14)
                    .background(Color.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(preferences.healthKitAuthorized ? Color.bmGreen : Color.bmBorder, lineWidth: preferences.healthKitAuthorized ? 1.5 : 0.5)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
            }
            .background(Color.bmBackground)
            .navigationTitle("Health data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.bmGreen, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        preferences.save()
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                }
            }
        }
    }

}
