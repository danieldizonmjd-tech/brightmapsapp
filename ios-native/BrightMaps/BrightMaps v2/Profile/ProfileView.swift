import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var preferences: UserPreferences
    @Environment(\.dismiss) private var dismiss

    @State private var showSavedRoutes = false

    private var userName: String {
        let name = appState.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = appState.userEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if !email.isEmpty && !email.localizedCaseInsensitiveContains("@auth.brightmaps.local") { return email }
        if appState.authProvider.lowercased() == "apple" || !appState.appleUserID.isEmpty { return "Apple ID Connected" }
        return "BrightMaps Pro"
    }

    private var userEmail: String {
        let email = appState.userEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.localizedCaseInsensitiveContains("@auth.brightmaps.local") else { return "" }
        return email
    }

    private var visibleHeaderEmail: String {
        let email = userEmail
        guard !email.isEmpty else { return "" }
        return email.caseInsensitiveCompare(userName) == .orderedSame ? "" : email
    }

    private var userInitials: String {
        let name = appState.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = userEmail
        let source = !name.isEmpty ? name : email
        let first = source.first.map { String($0).uppercased() } ?? ""
        return first.isEmpty ? "BM" : first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ProfileHeaderView(initials: userInitials, name: userName, email: visibleHeaderEmail)
                    ProfileStatsSection()
                    ProfilePlacesSection()

                    ProfileSectionHeader(title: "My routes")
                    Button {
                        showSavedRoutes = true
                    } label: {
                        ProfileRowView(
                            icon: "map.fill",
                            iconBg: Color.bmGreenLight,
                            iconColor: Color.bmGreen,
                            label: "Saved routes & logbook",
                            value: nil
                        )
                    }
                    .buttonStyle(.plain)

                    ProfileQuickLinksSection()
                }
            }
            .background(Color.bmBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .toolbarBackground(Color.bmGreen, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .sheet(isPresented: $showSavedRoutes) {
                SavedRoutesView()
            }
        }
    }
}

#Preview {
    ProfileView()
        .environmentObject(AppState())
        .environmentObject(UserPreferences())
        .environmentObject(TripLogStore())
}
