import SwiftUI

struct SubscriptionManagementView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var purchaseManager = PurchaseManager.shared

    @State private var isRestoring = false
    @State private var isOpeningAppleSettings = false
    @State private var message: String?

    private var hasProAccess: Bool {
        purchaseManager.isPro || TierManager.shared.isPaid
    }

    private var statusTitle: String {
        if hasProAccess { return "BrightMaps Pro is active" }
        if TrialManager.shared.isTrialActive { return TrialManager.shared.statusCopy }
        return "Free plan"
    }

    private var statusDetail: String {
        if hasProAccess {
            return "Your Pro features are available on this device."
        }
        if TrialManager.shared.isTrialActive {
            return "Your trial is active. You can restore purchases or open Apple subscription settings below."
        }
        return "No active BrightMaps Pro subscription was found on this device."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: hasProAccess ? "checkmark.seal.fill" : "creditcard.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(hasProAccess ? Color.forestGreen : Color.labelSecondary)

                        Text(statusTitle)
                            .font(.custom("Fraunces", size: 25, relativeTo: .title2).weight(.semibold))
                            .foregroundStyle(Color.labelPrimary)

                        Text(statusDetail)
                            .font(.custom("Plus Jakarta Sans", size: 14, relativeTo: .body))
                            .foregroundStyle(Color.labelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(spacing: 10) {
                        Button {
                            Task { await restorePurchases() }
                        } label: {
                            actionRow(
                                icon: "arrow.clockwise.circle.fill",
                                title: "Restore purchases",
                                subtitle: "Refresh your Pro access from StoreKit",
                                isLoading: isRestoring
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isRestoring || isOpeningAppleSettings)

                        Button {
                            Task { await openAppleSubscriptionSettings() }
                        } label: {
                            actionRow(
                                icon: "apple.logo",
                                title: "Open Apple subscription settings",
                                subtitle: "Cancel or change billing through Apple",
                                isLoading: isOpeningAppleSettings
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isRestoring || isOpeningAppleSettings)
                    }

                    if let message {
                        Text(message)
                            .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption))
                            .foregroundStyle(Color.labelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.forestGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Text("BrightMaps does not require you to re-enter your BrightMaps account to manage Pro. Apple may still require the App Store or sandbox Apple ID before showing billing controls.")
                        .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption2))
                        .foregroundStyle(Color.labelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
            }
            .background(Color.sheetBackground.ignoresSafeArea())
            .navigationTitle("Subscription")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await purchaseManager.loadProducts()
                await purchaseManager.updateProStatus(accessToken: appState.sessionToken)
            }
        }
    }

    private func actionRow(icon: String, title: String, subtitle: String, isLoading: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.forestGreen.opacity(0.10))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.forestGreen)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.custom("Plus Jakarta Sans", size: 15, relativeTo: .body).weight(.bold))
                    .foregroundStyle(Color.labelPrimary)
                Text(subtitle)
                    .font(.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption))
                    .foregroundStyle(Color.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            if isLoading {
                ProgressView()
                    .tint(Color.forestGreen)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.labelTertiary)
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @MainActor
    private func restorePurchases() async {
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }

        await purchaseManager.restorePurchases(accessToken: appState.sessionToken)
        await TierManager.shared.refreshTier()
        if purchaseManager.isPro || TierManager.shared.isPaid {
            message = "BrightMaps Pro is active."
        } else {
            message = purchaseManager.purchaseError ?? "No active BrightMaps Pro subscription was found for this Apple ID."
        }
    }

    @MainActor
    private func openAppleSubscriptionSettings() async {
        guard !isOpeningAppleSettings else { return }
        isOpeningAppleSettings = true
        defer { isOpeningAppleSettings = false }

        let opened = await AppStoreSubscriptionSettings.open()
        if !opened {
            message = "Apple subscription settings are unavailable until this device is signed in to the App Store or sandbox purchases."
        }
    }
}
