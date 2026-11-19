import SwiftUI
import AuthenticationServices
import CryptoKit
import Security
import UIKit
import LocalAuthentication
import StoreKit

private func displayableAuthEmail(_ rawEmail: String) -> String {
    let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !email.localizedCaseInsensitiveContains("@auth.brightmaps.local") else {
        return ""
    }
    return email
}

private func randomNonceString(length: Int = 32) -> String {
    precondition(length > 0)
    let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
    var result = ""
    var remainingLength = length

    while remainingLength > 0 {
        var random: UInt8 = 0
        let status = SecRandomCopyBytes(kSecRandomDefault, 1, &random)
        guard status == errSecSuccess else {
            fatalError("Unable to generate secure random bytes.")
        }
        if Int(random) < charset.count {
            result.append(charset[Int(random)])
            remainingLength -= 1
        }
    }

    return result
}

private func sha256(_ input: String) -> String {
    let inputData = Data(input.utf8)
    let hashedData = SHA256.hash(data: inputData)
    return hashedData.map { String(format: "%02x", $0) }.joined()
}

// MARK: - AccountView
struct AccountView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = false
    @State private var errorMsg: String? = nil
    @State private var subscriptionError: String? = nil
    @State private var showFavorites = false
    @State private var showSubscriptionManagement = false
    @State private var appleSignInNonce = ""
    @State private var hasAttemptedBiometricSignIn = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.brightMapsOffWhite.ignoresSafeArea()

                if appState.isSignedIn {
                    profileView
                } else {
                    authForm
                }
            }
            .navigationTitle(appState.isSignedIn ? "Account" : "Sign In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.labelTertiary).font(.system(size: 22))
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .brightMapsDidSignOut)) { _ in
                errorMsg = nil
                subscriptionError = nil
                isLoading = false
                showFavorites = false
                showSubscriptionManagement = false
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
            .task {
                guard !appState.isSignedIn,
                      canUseBiometricAppleSignIn,
                      !hasAttemptedBiometricSignIn else { return }
                hasAttemptedBiometricSignIn = true
                signInWithBiometrics()
            }
        }
    }

    // MARK: - Auth Form
    private var authForm: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "figure.walk.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(Color.forestGreen)
                    Text("BrightMaps")
                        .font(.brightTitle).fontWeight(.bold)
                        .foregroundStyle(Color.labelPrimary)
                    Text("Welcome back")
                        .font(.brightCaption).foregroundStyle(Color.labelSecondary)
                }
                .padding(.top, 20)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Continue with your Apple ID to connect BrightMaps Pro and restore it later.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)

                    AppleAuthorizationButton(
                        shouldRequestProfileScopes: appState.appleUserID.isEmpty,
                        onNonceCreated: { appleSignInNonce = $0 }
                    ) { result in
                        handleStandaloneAppleSignIn(result)
                    }
                    .frame(height: 50)
                    .opacity(isLoading ? 0.65 : 1)
                    .disabled(isLoading)
                    .accessibilityLabel("Continue with Apple")

                    if canUseBiometricAppleSignIn {
                        Button {
                            signInWithBiometrics()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: BiometricAuthManager.displayName == "Face ID" ? "faceid" : "lock.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                Text("Sign in with \(BiometricAuthManager.displayName)")
                                    .font(.brightCaption.weight(.bold))
                            }
                            .foregroundStyle(Color.labelPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.md)
                                    .stroke(Color.forestGreen.opacity(0.25), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)
                        .accessibilityLabel("Sign in with \(BiometricAuthManager.displayName)")
                    }
                }

                if let err = errorMsg {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.dangerRed)
                        Text(err).font(.brightCaption).foregroundStyle(Color.dangerRed)
                    }
                    .padding(12)
                    .background(Color.dangerRed.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }

                if isLoading {
                    ProgressView()
                        .tint(Color.forestGreen)
                }

                Spacer(minLength: 40)
            }
            .padding(.horizontal, Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Profile View (signed in)
    private var profileView: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.forestGreen)
                            .frame(width: 80, height: 80)
                        Text(initials)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Text(signedInDisplayName)
                        .font(.brightSubhead).fontWeight(.semibold)
                        .foregroundStyle(Color.labelPrimary)
                    if !signedInSubtitle.isEmpty {
                        Text(signedInSubtitle)
                            .font(.brightCaption).foregroundStyle(Color.labelSecondary)
                    }
                }
                .padding(.top, 24)

                Button { showFavorites = true } label: {
                    HStack {
                        Image(systemName: "heart.fill").foregroundStyle(Color.dangerRed)
                        Text("My Favorites")
                            .font(.brightCaption).fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12)).foregroundStyle(Color.labelTertiary)
                    }
                    .padding(Spacing.md)
                    .background(Color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }

                Button { showSubscriptionManagement = true } label: {
                    HStack {
                        Image(systemName: "creditcard.fill").foregroundStyle(Color.forestGreen)
                        Text("Manage Subscription")
                            .font(.brightCaption).fontWeight(.semibold)
                            .foregroundStyle(Color.labelPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12)).foregroundStyle(Color.labelTertiary)
                    }
                    .padding(Spacing.md)
                    .background(Color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }

                VStack(spacing: 0) {
                    accountRow(icon: "apple.logo", label: "Apple ID", value: appleConnectionLabel, color: Color.labelPrimary)
                    let visibleEmail = displayableAuthEmail(appState.userEmail)
                    if !visibleEmail.isEmpty {
                        Divider().padding(.leading, 52)
                        accountRow(icon: "envelope.fill", label: "Email", value: visibleEmail, color: Color.skyBlue)
                    }
                    Divider().padding(.leading, 52)
                    accountRow(icon: "shield.fill", label: "Account", value: authProviderLabel, color: Color.safeGreen)
                }
                .background(Color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                Button(action: {
                    withAnimation { appState.signOut() }
                }) {
                    Text("Sign Out")
                        .font(.brightCaption).fontWeight(.semibold)
                        .foregroundStyle(Color.dangerRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.dangerRed.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }

                Spacer(minLength: 40)
            }
            .padding(.horizontal, Spacing.md)
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesView().environmentObject(appState)
        }
    }

    // MARK: - Helpers

    private var initials: String {
        let email = displayableAuthEmail(appState.userEmail)
        let name = appState.userName.isEmpty ? email : appState.userName
        let words = name.split(separator: " ").prefix(2)
        if words.isEmpty { return "A" }
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    private var signedInDisplayName: String {
        let name = appState.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = displayableAuthEmail(appState.userEmail)
        if !name.isEmpty { return name }
        if !email.isEmpty { return email }
        return "Apple ID Connected"
    }

    private var signedInSubtitle: String {
        let email = displayableAuthEmail(appState.userEmail)
        guard !email.isEmpty else { return "" }
        return email.caseInsensitiveCompare(signedInDisplayName) == .orderedSame ? "" : email
    }

    private var authProviderLabel: String {
        appState.authProvider.lowercased() == "apple" || !appState.appleUserID.isEmpty
            ? "Apple"
            : "Signed in"
    }

    private var appleConnectionLabel: String {
        appState.appleUserID.isEmpty ? "Connected" : "Connected"
    }

    private var canUseBiometricAppleSignIn: Bool {
        !appState.refreshToken.isEmpty
            && BiometricAuthManager.isAvailable
    }

    private func accountRow(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(color)
                .frame(width: 28)
            Text(label).font(.brightCaption).foregroundStyle(Color.labelSecondary)
            Spacer()
            Text(value).font(.brightCaption).foregroundStyle(Color.labelPrimary)
        }
        .padding(.horizontal, Spacing.md).padding(.vertical, 14)
    }

    private func handleStandaloneAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        guard !isLoading else { return }
        switch result {
        case .failure(let error):
            errorMsg = error.localizedDescription
        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let data = credential.identityToken,
                let identityToken = String(data: data, encoding: .utf8)
            else {
                errorMsg = "Apple Sign In did not return an identity token."
                return
            }
            let fullName = [
                credential.fullName?.givenName,
                credential.fullName?.familyName
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            let authorizationCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            Task {
                let rawNonce = appleSignInNonce
                await finishStandaloneAppleAuth(
                    identityToken: identityToken,
                    rawNonce: rawNonce,
                    authorizationCode: authorizationCode,
                    appleUserID: credential.user,
                    email: credential.email,
                    fullName: fullName.isEmpty ? nil : fullName
                )
            }
        }
    }

    private func signInWithBiometrics() {
        guard !isLoading else { return }
        let refreshToken = appState.refreshToken
        guard !refreshToken.isEmpty else {
            errorMsg = "Continue with Apple once before using \(BiometricAuthManager.displayName)."
            return
        }
        isLoading = true
        errorMsg = nil
        Task {
            do {
                try await BiometricAuthManager.authenticate(
                    reason: "Use \(BiometricAuthManager.displayName) to unlock your BrightMaps Apple ID session."
                )
                let response = try await BrightMapsAPI.refreshAppleSession(refreshToken: refreshToken)
                await MainActor.run {
                    appState.sessionToken = response.token
                    appState.refreshToken = response.refreshToken ?? refreshToken
                    appState.authProvider = "apple"
                    if let provider = response.provider, !provider.isEmpty {
                        appState.authProvider = provider
                    }
                    PurchaseManager.shared.isPro = response.isPro
                    PurchaseManager.shared.isGuest = !response.isPro
                    isLoading = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    errorMsg = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func finishStandaloneAppleAuth(
        identityToken: String,
        rawNonce: String,
        authorizationCode: String?,
        appleUserID: String,
        email: String?,
        fullName: String?
    ) async {
        await MainActor.run {
            isLoading = true
            errorMsg = nil
        }
        do {
            let response = try await BrightMapsAPI.appleProSignIn(
                identityToken: identityToken,
                nonce: rawNonce,
                authorizationCode: authorizationCode,
                email: email,
                fullName: fullName
            )
            await MainActor.run {
                applyAppleAuthResponse(response, appleUserID: appleUserID, email: email, fullName: fullName)
                isLoading = false
                dismiss()
            }
        } catch {
            await MainActor.run {
                errorMsg = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func applyAppleAuthResponse(
        _ response: AuthResponse,
        appleUserID: String,
        email: String?,
        fullName: String?
    ) {
        let responseEmail = displayableAuthEmail(response.user.email)
        let credentialEmail = displayableAuthEmail(email ?? "")
        let responseName = response.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let credentialName = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        appState.sessionToken = response.token
        appState.refreshToken = response.refreshToken ?? ""
        appState.authProvider = response.provider ?? "apple"
        appState.appleUserID = appleUserID
        if !responseEmail.isEmpty {
            appState.userEmail = responseEmail
        } else if !credentialEmail.isEmpty {
            appState.userEmail = credentialEmail
        }
        if !responseName.isEmpty {
            appState.userName = responseName
        } else if !credentialName.isEmpty {
            appState.userName = credentialName
        }
        let hasLocalStoreKitPro = PurchaseManager.shared.isPro
        PurchaseManager.shared.isPro = hasLocalStoreKitPro
        PurchaseManager.shared.isGuest = !hasLocalStoreKitPro
        Task {
            await PurchaseManager.shared.updateProStatus(accessToken: response.token)
        }
    }

}

// MARK: - Pro Paywall + Auth

enum AuthSelectionFlow {
    case purchase
    case restore
}

struct PaywallView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var purchaseManager = PurchaseManager.shared

    @State private var isWorking = false
    @State private var subscriptionError: String?
    @State private var showSubscriptionManagement = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PaywallHeroCanvas()
                        .frame(height: 230)
                        .clipShape(RoundedRectangle(cornerRadius: 0))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Try Pro free for 3 days.")
                            .font(.custom("Fraunces", size: 32, relativeTo: .largeTitle).weight(.bold))
                            .foregroundStyle(Color.labelPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Then keep unlimited shade, comfort, and live navigation with a monthly or annual subscription.")
                            .font(.custom("Plus Jakarta Sans", size: 16, relativeTo: .body))
                            .foregroundStyle(Color.labelSecondary)
                    }
                    .padding(.horizontal, Spacing.md)

                    Text("BrightMaps Pro starts with a 3-day free trial and renews through your Apple ID unless cancelled. No BrightMaps account is required to purchase.")
                        .font(.custom("Fraunces", size: 16, relativeTo: .body).italic())
                        .foregroundStyle(Color(red: 0.52, green: 0.31, blue: 0.04))
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.98, green: 0.93, blue: 0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, Spacing.md)

                    VStack(alignment: .leading, spacing: 14) {
                        paywallFeature("Routes that keep you cool", "Shade-aware navigation in supported cities")
                        paywallFeature("Navigate by feel, not just speed", "Comfort overlays, live scoring, haptic cues")
                        paywallFeature("Your walk, your data", "HealthKit heat stress logging")
                        paywallFeature("Ready when you're offline", "Save routes before you go, no signal needed")
                    }
                    .padding(.horizontal, Spacing.md)

                    VStack(alignment: .center, spacing: 4) {
                        Text("3-day free trial")
                            .font(.custom("Fraunces", size: 32, relativeTo: .largeTitle).weight(.bold))
                            .foregroundStyle(Color.forestGreen)
                        Text("$4.99/month or $39.99/year after trial")
                            .font(.custom("Plus Jakarta Sans", size: 14, relativeTo: .caption))
                            .foregroundStyle(Color.labelSecondary)
                        Text("Annual saves 33% · Cancel anytime in Settings")
                            .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                            .foregroundStyle(Color.labelTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    VStack(spacing: 12) {
                        Button {
                            Task { await purchaseWithoutAuth() }
                        } label: {
                            Text("Start 3-Day Free Trial")
                                .font(.custom("Fraunces", size: 18, relativeTo: .headline).weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(Color.forestGreen)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .disabled(isWorking)

                        Button {
                            Task { await restoreWithoutAuth() }
                        } label: {
                            Text("Restore purchases")
                                .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption))
                                .foregroundStyle(Color.labelSecondary)
                        }
                        .disabled(isWorking)

                        if appState.isSignedIn {
                            Button {
                                showSubscriptionManagement = true
                            } label: {
                                Text("Manage subscription")
                                    .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption).weight(.semibold))
                                    .foregroundStyle(Color.forestGreen)
                            }
                            .disabled(isWorking)
                        }

                        if isWorking {
                            ProgressView()
                                .tint(Color.forestGreen)
                        }

                        // Apple-required subscription disclosure, adjacent to the CTA.
                        Text("BrightMaps Pro · 3-day free trial, then $4.99/month or $39.99/year. Subscription auto-renews until cancelled. Cancel anytime in Settings. Payment is charged to your Apple ID account.")
                            .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                            .foregroundStyle(Color.labelTertiary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, 28)
                }
            }
            .background(Color.sheetBackground.ignoresSafeArea())
            .navigationTitle("BrightMaps Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await purchaseManager.loadProducts()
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
        }
    }

    private func paywallFeature(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.forestGreen)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.custom("Fraunces", size: 16, relativeTo: .body).italic())
                    .foregroundStyle(Color.labelPrimary)
                Text(detail)
                    .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption))
                    .foregroundStyle(Color.labelSecondary)
            }
        }
    }

    @MainActor
    private func purchaseWithoutAuth() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        await purchaseManager.loadProducts()
        guard let product = purchaseManager.products.first else {
            subscriptionError = "BrightMaps Pro is not available in StoreKit yet."
            return
        }

        await purchaseManager.purchase(product, accessToken: appState.sessionToken)
        if purchaseManager.isPro {
            dismiss()
        } else if let purchaseError = purchaseManager.purchaseError {
            subscriptionError = purchaseError
        }
    }

    @MainActor
    private func restoreWithoutAuth() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        await purchaseManager.restorePurchases(accessToken: appState.sessionToken)
        if purchaseManager.isPro {
            dismiss()
        } else {
            subscriptionError = purchaseManager.purchaseError ?? "No Pro subscription was found for this Apple ID."
        }
    }

}

struct PaywallHeroCanvas: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let phase = (sin(t * 0.35) + 1) / 2
                let sunX = size.width * (0.15 + 0.7 * phase)
                let sunY = size.height * (0.18 + 0.18 * sin(t * 0.5))

                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.89, green: 0.96, blue: 0.92),
                            Color(red: 0.99, green: 0.92, blue: 0.76)
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    )
                )

                var sun = Path()
                sun.addEllipse(in: CGRect(x: sunX - 26, y: sunY - 26, width: 52, height: 52))
                context.fill(sun, with: .color(Color(red: 0.91, green: 0.52, blue: 0.08).opacity(0.9)))

                var shade = Path()
                shade.move(to: CGPoint(x: 0, y: size.height * 0.72))
                shade.addCurve(
                    to: CGPoint(x: size.width, y: size.height * 0.58),
                    control1: CGPoint(x: size.width * 0.25, y: size.height * (0.54 + 0.08 * phase)),
                    control2: CGPoint(x: size.width * 0.64, y: size.height * (0.80 - 0.12 * phase))
                )
                shade.addLine(to: CGPoint(x: size.width, y: size.height))
                shade.addLine(to: CGPoint(x: 0, y: size.height))
                shade.closeSubpath()
                context.fill(shade, with: .color(Color.forestGreen.opacity(0.42)))

                for i in 0..<7 {
                    let x = size.width * CGFloat(i) / 6
                    let height = size.height * (0.22 + CGFloat((i % 3)) * 0.05)
                    let rect = CGRect(x: x - 9, y: size.height - height, width: 18, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Color.forestGreen.opacity(0.58)))
                }
            }
        }
    }
}

struct AuthSelectionView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var purchaseManager = PurchaseManager.shared

    let flow: AuthSelectionFlow

    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var appleSignInNonce = ""

    private var headline: String {
        switch flow {
        case .purchase:
            return "First, let's set up your account"
        case .restore:
            return "Sign in to restore your Pro access"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Capsule()
                .fill(Color.labelTertiary.opacity(0.35))
                .frame(width: 38, height: 4)
                .padding(.top, 8)

            VStack(spacing: 6) {
                Text(headline)
                    .font(.custom("Fraunces", size: 22, relativeTo: .title2).weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)
                    .multilineTextAlignment(.center)
                Text("Your Pro unlock is tied to your account so you can restore it on any device.")
                    .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption))
                    .foregroundStyle(Color.labelSecondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 12) {
                AppleAuthorizationButton(
                    shouldRequestProfileScopes: appState.appleUserID.isEmpty,
                    onNonceCreated: { appleSignInNonce = $0 }
                ) { result in
                    handleAppleSignIn(result)
                }
                .frame(height: 50)
                .opacity(isWorking ? 0.65 : 1)
                .disabled(isWorking)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                    .foregroundStyle(Color.dangerRed)
                    .multilineTextAlignment(.center)
            } else if isWorking {
                ProgressView()
                    .tint(Color.forestGreen)
            }

            Button("Cancel") {
                dismiss()
            }
            .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption))
            .foregroundStyle(Color.labelSecondary)
            .disabled(isWorking)

            VStack(spacing: 6) {
                Text("By continuing, you agree to our Terms of Use and Privacy Policy. BrightMaps Pro is a 3-day free trial, then $4.99/month or $39.99/year. Auto-renews until cancelled.")
                    .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                    .foregroundStyle(Color.labelTertiary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 14) {
                    Link("Terms of Use", destination: URL(string: "https://brightmaps.app/terms")!)
                    Text("·").foregroundStyle(Color.labelTertiary)
                    Link("Privacy Policy", destination: URL(string: "https://brightmaps.app/privacy")!)
                }
                .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                .foregroundStyle(Color.forestGreen)
            }
            .padding(.bottom, 8)
        }
        .padding(.horizontal, Spacing.md)
        .background(Color.sheetBackground)
    }

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        guard !isWorking else { return }
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let data = credential.identityToken,
                let identityToken = String(data: data, encoding: .utf8)
            else {
                errorMessage = "Apple Sign In did not return an identity token."
                return
            }
            let fullName = [
                credential.fullName?.givenName,
                credential.fullName?.familyName
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            let authorizationCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            Task {
                let rawNonce = appleSignInNonce
                await finishAuth(
                    identityToken: identityToken,
                    rawNonce: rawNonce,
                    authorizationCode: authorizationCode,
                    appleUserID: credential.user,
                    email: credential.email,
                    fullName: fullName.isEmpty ? nil : fullName
                )
            }
        }
    }

    private func finishAuth(
        identityToken: String,
        rawNonce: String,
        authorizationCode: String?,
        appleUserID: String,
        email: String?,
        fullName: String?
    ) async {
        await MainActor.run {
            isWorking = true
            errorMessage = nil
        }
        do {
            let response = try await BrightMapsAPI.appleProSignIn(
                identityToken: identityToken,
                nonce: rawNonce,
                authorizationCode: authorizationCode,
                email: email,
                fullName: fullName
            )
            await MainActor.run {
                let responseEmail = displayableAuthEmail(response.user.email)
                let credentialEmail = displayableAuthEmail(email ?? "")
                let responseName = response.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let credentialName = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                appState.sessionToken = response.token
                appState.refreshToken = response.refreshToken ?? ""
                appState.authProvider = response.provider ?? "apple"
                appState.appleUserID = appleUserID
                if !responseEmail.isEmpty {
                    appState.userEmail = responseEmail
                } else if !credentialEmail.isEmpty {
                    appState.userEmail = credentialEmail
                }
                if !responseName.isEmpty {
                    appState.userName = responseName
                } else if !credentialName.isEmpty {
                    appState.userName = credentialName
                }
                let hasLocalStoreKitPro = purchaseManager.isPro
                purchaseManager.isPro = hasLocalStoreKitPro
                purchaseManager.isGuest = !hasLocalStoreKitPro
                Task {
                    await purchaseManager.updateProStatus(accessToken: response.token)
                }
            }
            await continueAfterAuth()
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isWorking = false
            }
        }
    }

    private func continueAfterAuth() async {
        switch flow {
        case .purchase:
            await purchaseManager.loadProducts()
            guard let product = purchaseManager.products.first else {
                await MainActor.run {
                    errorMessage = "BrightMaps Pro is not available in StoreKit yet."
                    isWorking = false
                }
                return
            }
            await purchaseManager.purchase(product, accessToken: appState.sessionToken)
        case .restore:
            await purchaseManager.restorePurchases(accessToken: appState.sessionToken)
        }

        await MainActor.run {
            isWorking = false
            if purchaseManager.isPro {
                dismiss()
            } else if purchaseManager.purchaseError == nil {
                errorMessage = flow == .restore
                    ? "No Pro purchase found for this account."
                    : "Purchase was not completed."
            } else {
                errorMessage = purchaseManager.purchaseError
            }
        }
    }
}

struct AppleAuthorizationButton: UIViewRepresentable {
    var shouldRequestProfileScopes: Bool = true
    var onNonceCreated: (String) -> Void = { _ in }
    let onCompletion: (Result<ASAuthorization, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            shouldRequestProfileScopes: shouldRequestProfileScopes,
            onNonceCreated: onNonceCreated,
            onCompletion: onCompletion
        )
    }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .continue, style: .black)
        button.cornerRadius = 8
        button.addTarget(context.coordinator, action: #selector(Coordinator.startAuthorization), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: ASAuthorizationAppleIDButton, context: Context) {}

    final class Coordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
        let onCompletion: (Result<ASAuthorization, Error>) -> Void
        let shouldRequestProfileScopes: Bool
        let onNonceCreated: (String) -> Void

        init(
            shouldRequestProfileScopes: Bool,
            onNonceCreated: @escaping (String) -> Void,
            onCompletion: @escaping (Result<ASAuthorization, Error>) -> Void
        ) {
            self.shouldRequestProfileScopes = shouldRequestProfileScopes
            self.onNonceCreated = onNonceCreated
            self.onCompletion = onCompletion
        }

        @objc func startAuthorization() {
            let provider = ASAuthorizationAppleIDProvider()
            let request = provider.createRequest()
            let rawNonce = randomNonceString()
            request.nonce = sha256(rawNonce)
            if shouldRequestProfileScopes {
                request.requestedScopes = [.fullName, .email]
            }
            onNonceCreated(rawNonce)
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
            onCompletion(.success(authorization))
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
            onCompletion(.failure(error))
        }

        func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

extension UIApplication {
    func brightMapsTopViewController(
        base: UIViewController? = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?
            .rootViewController
    ) -> UIViewController? {
        if let nav = base as? UINavigationController {
            return brightMapsTopViewController(base: nav.visibleViewController)
        }
        if let tab = base as? UITabBarController, let selected = tab.selectedViewController {
            return brightMapsTopViewController(base: selected)
        }
        if let presented = base?.presentedViewController {
            return brightMapsTopViewController(base: presented)
        }
        return base
    }
}
