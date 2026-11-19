import SwiftUI

struct JourneyHistoryTab: View {
    @EnvironmentObject var appState: AppState
    @State private var viewModel = JourneyHistoryViewModel()
    @State private var selectedJourney: JourneyPreview?

    private let periods: [(label: String, value: String)] = [
        ("This week", "week"),
        ("This month", "month"),
        ("All time", "all_time")
    ]

    var body: some View {
        NavigationStack {
            Group {
                if FeatureGate.isEnabled(.journeyHistory) {
                    content
                } else {
                    locked
                }
            }
            .navigationTitle("History")
            .task { await viewModel.load(authToken: appState.sessionToken) }
            .sheet(item: $selectedJourney) { journey in
                JourneyDetailView(journey: journey)
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Period", selection: Binding(
                    get: { viewModel.selectedPeriod },
                    set: { viewModel.selectedPeriod = $0; Task { await viewModel.load(authToken: appState.sessionToken) } }
                )) {
                    ForEach(periods, id: \.value) { period in
                        Text(period.label).tag(period.value)
                    }
                }
                .pickerStyle(.segmented)

                if let summary = viewModel.summary {
                    JourneySummaryCard(summary: summary)
                }

                LazyVStack(spacing: 10) {
                    ForEach(viewModel.journeys) { journey in
                        Button { selectedJourney = journey } label: {
                            JourneyRowView(journey: journey)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(Color(hex: "#F0F5F0").ignoresSafeArea())
    }

    private var locked: some View {
        VStack(spacing: 14) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 34))
                .foregroundStyle(Color(hex: "#D4A843"))
            Text("Your journey history")
                .font(.custom("Fraunces", size: 24).weight(.semibold))
                .foregroundStyle(Color(hex: "#1C3A2B"))
            FeatureTeaser(
                featureName: "BrightMaps Pro",
                reason: "Keep a personal comfort record for every trip",
                onUpgradeTap: { PaywallCoordinator.shared.present() }
            )
            .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "#F0F5F0").ignoresSafeArea())
    }
}

#Preview {
    JourneyHistoryTab()
        .environmentObject(AppState())
}
