import SwiftUI

struct OnboardingPrioritiesView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @ObservedObject private var purchaseManager = PurchaseManager.shared
    @State private var showPaywall = false

    private let comparisons: [(feature: String, free: String, pro: String)] = [
        ("Route planning", "Unlimited", "Unlimited"),
        ("BrightMaps account", "Included", "Included"),
        ("Walking, biking, and transit", "Included", "Included"),
        ("Shade-aware routes", "Not included", "Included"),
        ("Explore and comfort tools", "Not included", "Included"),
        ("Saved routes, places, and history", "Included", "Included"),
        ("Apple Health integration", "Not included", "Account + Pro"),
        ("Personalized preferences", "Not included", "Account + Pro")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Free or Pro. You choose.")
                            .font(.sectionTitle)
                            .foregroundStyle(Color.warmIvory)
                        Text("Start free with core navigation, or unlock the complete BrightMaps experience.")
                            .font(.brightBody)
                            .foregroundStyle(Color.warmIvory.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .onboardingReveal(0)

                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text("Feature")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Free")
                                .frame(width: 78)
                            Text("Pro")
                                .frame(width: 78)
                        }
                        .font(.brightCaption.weight(.bold))
                        .foregroundStyle(Color.warmIvory.opacity(0.72))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        ForEach(comparisons, id: \.feature) { item in
                            Divider().overlay(Color.warmIvory.opacity(0.12))
                            HStack(spacing: 8) {
                                Text(item.feature)
                                    .font(.brightCaption.weight(.semibold))
                                    .foregroundStyle(Color.warmIvory)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                tierValue(item.free, included: item.free != "Not included")
                                tierValue(item.pro, included: true)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                        }
                    }
                    .background(Color.warmIvory.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.warmIvory.opacity(0.14), lineWidth: 1)
                    )
                    .onboardingReveal(1)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Eligible new subscribers can start a 3-day Pro trial. Your local price and renewal period appear before purchase.")
                            .font(.brightTiny)
                            .foregroundStyle(Color.warmIvory.opacity(0.68))
                            .fixedSize(horizontal: false, vertical: true)

                        Text("An account is not required to purchase Pro. Without one, Apple Health integration and personalized preferences are unavailable.")
                            .font(.brightTiny)
                            .foregroundStyle(Color.warmIvory.opacity(0.68))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .onboardingReveal(2)
                }
                .padding(.horizontal, 24)
                .padding(.top, 38)
                .padding(.bottom, 18)
            }

            VStack(spacing: 10) {
                OnboardingProgressDots(current: 3, total: 7)

                Button {
                    if purchaseManager.isPro {
                        coordinator.advance()
                    } else {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showPaywall = true
                    }
                } label: {
                    Text(purchaseManager.isPro ? "Continue with Pro" : "View Pro plans")
                        .font(.buttonPrimary)
                        .foregroundStyle(Color.brightMapsForest)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.brightMapsAmber)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(OnboardingPressStyle())

                HStack(spacing: 12) {
                    Button("Back") { coordinator.goBack() }
                        .buttonStyle(OnboardingPressStyle())
                    Spacer()
                    Button("Continue with Free") { coordinator.advance() }
                        .buttonStyle(OnboardingPressStyle())
                }
                .font(.brightCaption.weight(.semibold))
                .foregroundStyle(Color.warmIvory)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(Color.brightMapsForest)
        }
        .background(ScrapbookBackdrop())
        .sheet(isPresented: $showPaywall) {
            ProPaywallView()
        }
        .onChange(of: purchaseManager.isPro) { _, isPro in
            guard isPro else { return }
            showPaywall = false
            coordinator.advance()
        }
    }

    private func tierValue(_ text: String, included: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: included ? "checkmark.circle.fill" : "minus.circle")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(included ? Color.brightMapsAmber : Color.warmIvory.opacity(0.38))
            Text(text)
                .font(.brightTiny.weight(.semibold))
                .foregroundStyle(Color.warmIvory.opacity(included ? 0.86 : 0.48))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.78)
        }
        .frame(width: 78)
    }
}
