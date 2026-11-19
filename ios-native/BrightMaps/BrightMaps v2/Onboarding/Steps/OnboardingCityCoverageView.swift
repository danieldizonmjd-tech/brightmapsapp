import SwiftUI

struct OnboardingCityCoverageView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @AppStorage("homeCitySlug") private var homeCitySlug: String = "atlanta"

    private var selectedCity: VerifiedShadeCity {
        VerifiedShadeCity.city(for: homeCitySlug) ?? VerifiedShadeCity.all[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    TornPhotoCard(imageName: "OnboardingPineGrove", width: 148, height: 108, rotation: -4, seed: 11)
                        .scrapbookEntrance(0)

                    VStack(alignment: .leading, spacing: 8) {
                        ZStack(alignment: .bottomLeading) {
                            Text("Shade routing works everywhere")
                                .font(.sectionTitle)
                                .foregroundStyle(Color.warmIvory)
                                .fixedSize(horizontal: false, vertical: true)
                            HandDrawnUnderline(color: .brightMapsAmber, delay: 0.7)
                                .frame(width: 150, height: 12)
                                .offset(x: 2, y: 14)
                        }
                        Text("Every U.S. address gets a real shade estimate from satellite tree data. In 25 cities, we go further and model building shadows too — pick your home city below for the most precise routing.")
                            .font(.brightBody)
                            .foregroundStyle(Color.warmIvory.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                    .onboardingReveal(1)

                    VStack(alignment: .leading, spacing: 12) {
                        Picker("City", selection: $homeCitySlug) {
                            ForEach(VerifiedShadeCity.all) { city in
                                Text(city.name).tag(city.slug)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Color.brightMapsAmber)

                        VerifiedShadeCoveragePreview(
                            city: selectedCity,
                            titleColor: Color.warmIvory,
                            detailColor: Color.warmIvory.opacity(0.6),
                            coordinateColor: Color.warmIvory.opacity(0.78)
                        )
                    }
                    .padding(14)
                    .background(Color.warmIvory.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.warmIvory.opacity(0.14), lineWidth: 1)
                    )
                    .onboardingReveal(2)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Verified city vs. everywhere else")
                            .font(.brightCaption.weight(.bold))
                            .foregroundStyle(Color.warmIvory.opacity(0.85))

                        ShadeCoverageComparisonView(
                            captionColor: Color.warmIvory.opacity(0.78),
                            startWithCityView: false
                        )
                    }
                    .padding(14)
                    .background(Color.warmIvory.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.warmIvory.opacity(0.14), lineWidth: 1)
                    )
                    .onboardingReveal(3)
                }
                .padding(.horizontal, 24)
                .padding(.top, 38)
                .padding(.bottom, 18)
            }

            OnboardingNavBar(
                currentStep: 1,
                totalSteps: 7,
                backLabel: "Back",
                continueLabel: "Continue",
                onBack: { coordinator.goBack() },
                onContinue: { coordinator.advance() }
            )
        }
        .background(ScrapbookBackdrop())
    }
}
