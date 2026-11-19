import StoreKit
import SwiftUI

struct ProPaywallView: View {

    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var purchaseManager = PurchaseManager.shared
    @State private var selectedPlan: PlanOption = .annual
    @State private var isPurchasing = false
    @State private var showError = false
    @State private var purchaseErrorMessage = "Something went wrong. Please try again."
    @State private var introEligibility: [String: Bool] = [:]

    enum PlanOption: CaseIterable {
        case monthly
        case annual

        var displayPrice: String {
            switch self {
            case .monthly: return "$4.99/mo"
            case .annual: return "$39.99/yr"
            }
        }

        var perMonthEquivalent: String {
            switch self {
            case .monthly: return "$4.99 per month"
            case .annual: return "$3.33 per month, billed annually"
            }
        }

        var badge: String? {
            switch self {
            case .annual: return "BEST VALUE - SAVE 33%"
            case .monthly: return nil
            }
        }

        var productID: String {
            switch self {
            case .monthly: return "com.brightmaps.app.monthly.pro"
            case .annual: return "com.brightmaps.app.annual.pro"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                comparisonSection
                shadeCoverageSection
                trialExpiredBanner
                planSection
                callToAction
            }
        }
        .background(Color.bmBackground.ignoresSafeArea())
        .alert("Purchase failed", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(purchaseErrorMessage)
        }
        .task {
            await purchaseManager.loadProducts()
            for product in purchaseManager.products {
                if let subscription = product.subscription {
                    introEligibility[product.id] = await subscription.isEligibleForIntroOffer
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(16)
                    .padding(.top, 8)
            }
            .buttonStyle(.plain)
        }
    }

    private var hero: some View {
        ZStack {
            LinearGradient(
                colors: [Color.bmGreenDark, Color.bmGreen, Color(hex: "#23895A")],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [Color.bmAmber.opacity(0.30), .clear],
                center: .bottom,
                startRadius: 0,
                endRadius: 240
            )

            VStack(spacing: 18) {
                BrightMapsLogoMark(size: 118, glow: false)
                    .shadow(color: Color.black.opacity(0.20), radius: 18, y: 12)

                Text("BrightMaps Pro")
                    .font(PaywallTypography.heroTitle)
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.68)
                    .allowsTightening(true)
                    .frame(maxWidth: .infinity)

                Text("A calmer, cooler way to walk and ride.")
                    .font(PaywallTypography.heroSubtitle)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)

                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .black))
                    Text("Shade, comfort, and live navigation")
                        .font(PaywallTypography.pill)
                }
                .foregroundStyle(Color.bmGreenDark)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.white.opacity(0.88), in: Capsule())
            }
            .padding(.top, 34)
            .padding(.bottom, 44)
            .padding(.horizontal, 28)
        }
        .ignoresSafeArea(edges: .top)
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProSectionHeader("FREE VS PRO")
                .padding(.top, 32)

            Text("Free includes unlimited routing and account features. Pro adds shade-aware routing, preferences, and Apple Health integration.")
                .font(PaywallTypography.comparisonIntro)
                .foregroundStyle(Color.bmTextSecond)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                HStack {
                    Text("Feature")
                        .font(PaywallTypography.tableHeader)
                        .foregroundStyle(Color.bmTextSecond)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Free")
                        .font(PaywallTypography.tableHeader)
                        .foregroundStyle(Color.bmTextSecond)
                        .frame(width: 72)
                    Text("Pro")
                        .font(PaywallTypography.tableHeader)
                        .foregroundStyle(Color.bmTextSecond)
                        .frame(width: 72)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                ForEach(PlanComparisonRow.defaultRows) { row in
                    PlanComparisonRowView(row: row)
                    if row.id != PlanComparisonRow.defaultRows.last?.id {
                        Divider()
                            .background(Color.bmBorder)
                            .padding(.leading, 16)
                    }
                }
            }
            .background(Color.bmCardBg)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.bmBorder, lineWidth: 0.5)
            )
            .shadow(color: Color.bmGreen.opacity(0.08), radius: 18, y: 8)
        }
        .padding(.horizontal, 20)
    }

    private var shadeCoverageSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProSectionHeader("WHERE SHADE ROUTING IS STRONGEST")
                .padding(.top, 32)

            Text("Pro unlocks shade-aware routing everywhere. In a verified city, it's built from real tree canopy, building shadows, and time of day — not just a nationwide estimate.")
                .font(PaywallTypography.comparisonIntro)
                .foregroundStyle(Color.bmTextSecond)
                .fixedSize(horizontal: false, vertical: true)

            ShadeCoverageComparisonView(captionColor: Color.bmTextSecond)
                .padding(16)
                .background(Color.bmCardBg)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.bmBorder, lineWidth: 0.5)
                )
                .shadow(color: Color.bmGreen.opacity(0.08), radius: 18, y: 8)
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var trialExpiredBanner: some View {
        if TrialManager.shared.isTrialExpired {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.xmark")
                    .foregroundStyle(Color.bmAmber)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your free trial has ended.")
                        .font(PaywallTypography.body.weight(.bold))
                        .foregroundStyle(Color.bmText)
                    Text("Subscribe to keep Pro, or close this screen to continue on the free tier.")
                        .font(PaywallTypography.legal)
                        .foregroundStyle(Color.bmTextSecond)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(Color.bmAmber.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 20)
            .padding(.top, 24)
        }
    }

    private var planSection: some View {
        VStack(spacing: 12) {
            ProSectionHeader("CHOOSE YOUR PLAN")
                .padding(.horizontal, 24)
                .padding(.top, 32)

            ForEach(PlanOption.allCases, id: \.self) { plan in
                PlanOptionCard(
                    plan: plan,
                    product: purchaseManager.products.first(where: { $0.id == plan.productID }),
                    isSelected: selectedPlan == plan,
                    onTap: { selectedPlan = plan }
                )
            }
            .padding(.horizontal, 20)
        }
    }

    private var callToAction: some View {
        VStack(spacing: 12) {
            Button {
                Task { await purchase(selectedPlan) }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(
                            LinearGradient(
                                colors: [Color.bmGreen, Color.bmGreenDark],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 52)

                    if isPurchasing {
                        ProgressView().tint(.white)
                    } else {
                        HStack(spacing: 10) {
                            PurpleUpgradeStar(size: 19)
                            Text(purchaseButtonTitle)
                            .font(PaywallTypography.cta)
                            .foregroundStyle(.white)
                        }
                    }
                }
            }
            .disabled(isPurchasing)
            .padding(.horizontal, 20)

            Button("Restore purchases") {
                Task { await restorePurchases() }
            }
            .font(PaywallTypography.link)
            .foregroundStyle(Color.bmTextSecond)

            if !appState.isSignedIn {
                Text("No account is required to purchase Pro. Sign in later to use Apple Health integration and personalized route preferences.")
                    .font(PaywallTypography.legal)
                    .foregroundStyle(Color.bmTextSecond)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            // Apple-required disclosure, adjacent to the subscription CTA.
            Text(subscriptionDisclosure)
                .font(PaywallTypography.legal)
                .foregroundStyle(Color.bmTextSecond)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            // Apple-required functional links to the EULA (Terms of Use) and Privacy Policy.
            HStack(spacing: 18) {
                Link("Terms of Use", destination: URL(string: "https://brightmaps.app/terms")!)
                Text("·").foregroundStyle(Color.bmTextSecond)
                Link("Privacy Policy", destination: URL(string: "https://brightmaps.app/privacy")!)
            }
            .font(PaywallTypography.legal)
            .foregroundStyle(Color.bmTextSecond)
            .padding(.bottom, 40)
        }
        .padding(.top, 24)
    }

    private func purchase(_ plan: PlanOption) async {
        isPurchasing = true
        defer { isPurchasing = false }

        purchaseManager.purchaseError = nil
        await purchaseManager.loadProducts()
        guard let product = purchaseManager.products.first(where: { $0.id == plan.productID }) else {
            purchaseErrorMessage = "BrightMaps Pro is temporarily unavailable from the App Store. Please try again later."
            showError = true
            return
        }

        await purchaseManager.purchase(product, accessToken: appState.sessionToken)
        if purchaseManager.isPro {
            await TierManager.shared.refreshTier()
            dismiss()
        } else if let error = purchaseManager.purchaseError, !error.isEmpty {
            purchaseErrorMessage = error
            showError = true
        }
    }

    private var selectedProduct: Product? {
        purchaseManager.products.first(where: { $0.id == selectedPlan.productID })
    }

    private var selectedPlanPeriod: String {
        selectedPlan == .annual ? "year" : "month"
    }

    private var selectedPlanPrice: String {
        selectedProduct?.displayPrice ?? selectedPlan.displayPrice
    }

    private var selectedPlanHasTrial: Bool {
        introEligibility[selectedPlan.productID] == true
    }

    private var purchaseButtonTitle: String {
        if selectedPlanHasTrial {
            return "Start 3-day trial - then \(selectedPlanPrice)/\(selectedPlanPeriod)"
        }
        return "Subscribe for \(selectedPlanPrice)/\(selectedPlanPeriod)"
    }

    private var subscriptionDisclosure: String {
        let trial = selectedPlanHasTrial ? "3-day free trial, then " : ""
        return "BrightMaps Pro · \(trial)\(selectedPlanPrice) per \(selectedPlanPeriod). Subscription auto-renews until cancelled. Cancel anytime in Apple subscription settings."
    }

    private func restorePurchases() async {
        await purchaseManager.restorePurchases(accessToken: appState.sessionToken)
        await TierManager.shared.refreshTier()
        if let error = purchaseManager.purchaseError, !purchaseManager.isPro {
            purchaseErrorMessage = error
            showError = true
        }
    }
}

struct PlanComparisonRow: Identifiable {
    let id: String
    let title: String
    let isFreeIncluded: Bool
    let isProIncluded: Bool

    static let defaultRows: [PlanComparisonRow] = [
        // Shared features stay at the top so Free never feels intentionally degraded.
        PlanComparisonRow(
            id: "turn-by-turn",
            title: "Turn-by-turn navigation",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "elevation-data",
            title: "Elevation data",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "destination-search",
            title: "Destination search",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "live-navigation",
            title: "Live navigation",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "unlimited-routes",
            title: "Unlimited route planning",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "shade-routing",
            title: "Shade-aware routing",
            isFreeIncluded: false,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "uv-pollen",
            title: "UV and pollen routing",
            isFreeIncluded: false,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "place-details",
            title: "Place hours, ratings, and websites",
            isFreeIncluded: false,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "premium-widgets",
            title: "Premium navigation widgets",
            isFreeIncluded: false,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "saved-routes",
            title: "Saved routes and locations",
            isFreeIncluded: true,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "health-integration",
            title: "Apple Health integration",
            isFreeIncluded: false,
            isProIncluded: true
        ),
        PlanComparisonRow(
            id: "route-preferences",
            title: "Personalized route preferences",
            isFreeIncluded: false,
            isProIncluded: true
        )
    ]
}

struct PlanComparisonRowView: View {
    let row: PlanComparisonRow

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(row.title)
                .font(PaywallTypography.rowTitle)
                .foregroundStyle(Color.bmText)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, alignment: .leading)

            PlanAvailabilityCell(isIncluded: row.isFreeIncluded)
                .frame(width: 72)
            PlanAvailabilityCell(isIncluded: row.isProIncluded)
                .frame(width: 72)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

struct PlanAvailabilityCell: View {
    let isIncluded: Bool

    var body: some View {
        Group {
            if isIncluded {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .black))
                    .foregroundStyle(Color.bmGreen)
                    .accessibilityLabel("Included")
            } else {
                Text("-")
                    .font(PaywallTypography.dash)
                    .foregroundStyle(Color.bmTextSecond.opacity(0.58))
                    .accessibilityLabel("Not included")
            }
        }
        .frame(height: 24)
    }
}

struct ProFeatureRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let isFreeIncluded: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.bmText)
                    if isFreeIncluded {
                        Text("FREE")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(Color.bmGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.bmGreenLight)
                            .clipShape(Capsule())
                    }
                }
                Text(subtitle)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }

            Spacer()

            Image(systemName: isFreeIncluded ? "checkmark" : "lock.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isFreeIncluded ? Color.bmGreen : Color.bmTextSecond.opacity(0.5))
        }
        .padding(14)
        .background(Color.bmCardBg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.bmBorder, lineWidth: 0.5)
        )
    }
}

struct PlanOptionCard: View {
    let plan: ProPaywallView.PlanOption
    let product: Product?
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if let badge = plan.badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.bmAmber)
                            .clipShape(Capsule())
                    }
                    Text(product.map { "\($0.displayPrice)/\(plan == .annual ? "yr" : "mo")" } ?? plan.displayPrice)
                        .font(PaywallTypography.planPrice)
                        .foregroundStyle(Color.bmText)
                    Text(plan == .annual ? "Billed annually" : "Billed monthly")
                        .font(PaywallTypography.planSubhead)
                        .foregroundStyle(Color.bmTextSecond)
                }
                Spacer()
                ZStack {
                    Circle()
                        .stroke(
                            isSelected ? Color.bmGreen : Color.bmBorder,
                            lineWidth: isSelected ? 2.5 : 1.5
                        )
                        .frame(width: 24, height: 24)
                    if isSelected {
                        Circle()
                            .fill(Color.bmGreen)
                            .frame(width: 14, height: 14)
                    }
                }
            }
            .padding(16)
            .background(Color.bmCardBg)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.bmGreen : Color.bmBorder, lineWidth: isSelected ? 2 : 0.5)
            )
            .shadow(color: isSelected ? Color.bmGreen.opacity(0.15) : .clear, radius: 8, y: 4)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.2), value: isSelected)
    }
}

struct ProSectionHeader: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(PaywallTypography.sectionHeader)
            .foregroundStyle(Color.bmTextSecond)
            .kerning(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum PaywallTypography {
    static let heroTitle = Font.custom("Fraunces", size: 38, relativeTo: .largeTitle).weight(.black)
    static let heroSubtitle = Font.custom("Fraunces", size: 18, relativeTo: .title3).weight(.semibold)
    static let pill = Font.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption).weight(.black)
    static let sectionHeader = Font.custom("Plus Jakarta Sans", size: 11, relativeTo: .caption).weight(.black)
    static let comparisonIntro = Font.custom("Plus Jakarta Sans", size: 13, relativeTo: .callout).weight(.semibold)
    static let tableHeader = Font.custom("Plus Jakarta Sans", size: 12, relativeTo: .caption).weight(.black)
    static let rowTitle = Font.custom("Plus Jakarta Sans", size: 14, relativeTo: .callout).weight(.bold)
    static let body = Font.custom("Plus Jakarta Sans", size: 14, relativeTo: .body).weight(.semibold)
    static let cta = Font.custom("Fraunces", size: 17, relativeTo: .headline).weight(.black)
    static let link = Font.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption).weight(.medium)
    static let legal = Font.custom("Plus Jakarta Sans", size: 11, relativeTo: .caption2)
    static let dash = Font.custom("Plus Jakarta Sans", size: 20, relativeTo: .body).weight(.bold)
    static let planPrice = Font.custom("Fraunces", size: 24, relativeTo: .title3).weight(.black)
    static let planSubhead = Font.custom("Plus Jakarta Sans", size: 13, relativeTo: .caption).weight(.medium)
}

#Preview("Pro Paywall") {
    ProPaywallView()
        .environmentObject(AppState())
}
