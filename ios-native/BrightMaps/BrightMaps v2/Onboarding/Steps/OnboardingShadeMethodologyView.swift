import SwiftUI

struct OnboardingShadeMethodologyView: View {
    @EnvironmentObject var coordinator: OnboardingCoordinator

    private struct MethodStep {
        let icon: String
        let title: String
        let detail: String
    }

    private let steps: [MethodStep] = [
        MethodStep(
            icon: "globe.americas.fill",
            title: "Real tree cover, from satellites",
            detail: "We use U.S. government satellite imagery to map tree canopy across the entire country, down to the meter — not a guess based on your neighborhood's zip code."
        ),
        MethodStep(
            icon: "sun.max.fill",
            title: "The sun's actual position",
            detail: "In verified cities, we calculate exactly where the sun is at every moment and cast real shadows from building footprints — the same math used to site solar panels, pointed at sidewalks instead."
        ),
        MethodStep(
            icon: "arrow.triangle.turn.up.right.diamond.fill",
            title: "One shade score, every block",
            detail: "Tree cover and building shadows combine into a single score for each street segment. That score is what colors your route and steers you toward the shadiest path."
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    HStack {
                        Spacer()
                        TornPhotoCard(imageName: "OnboardingCanopyTunnel", width: 210, height: 140, rotation: 3, seed: 27)
                            .scrapbookEntrance(0)
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("How shade gets calculated")
                            .font(.sectionTitle)
                            .foregroundStyle(Color.warmIvory)
                        Text("Not a guess — real data, run through real physics.")
                            .font(.brightBody)
                            .foregroundStyle(Color.warmIvory.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .onboardingReveal(1)

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            methodRow(step: step, isLast: index == steps.count - 1)
                                .onboardingReveal(index + 2)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 18)
            }

            OnboardingNavBar(
                currentStep: 2,
                totalSteps: 7,
                backLabel: "Back",
                continueLabel: "Continue",
                onBack: { coordinator.goBack() },
                onContinue: { coordinator.advance() }
            )
        }
        .background(ScrapbookBackdrop())
    }

    private func methodRow(step: MethodStep, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color.warmIvory.opacity(0.94))
                        .frame(width: 36, height: 36)
                        .shadow(color: .black.opacity(0.28), radius: 4, x: 0, y: 2)
                    Image(systemName: step.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.brightMapsForest)
                }
                if !isLast {
                    Rectangle()
                        .fill(Color.warmIvory.opacity(0.16))
                        .frame(width: 1.5)
                        .frame(minHeight: 34)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.brightBody.weight(.bold))
                    .foregroundStyle(Color.warmIvory)
                Text(step.detail)
                    .font(.brightCaption)
                    .foregroundStyle(Color.warmIvory.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isLast ? 0 : 18)
        }
    }
}
