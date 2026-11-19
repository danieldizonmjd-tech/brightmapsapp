import SwiftUI
import Combine

final class OnboardingCoordinator: ObservableObject {
    @Published var currentStep: Int = 0
    let totalSteps = 7

    func advance() {
        guard currentStep < totalSteps - 1 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(duration: 0.42, bounce: 0.22)) {
            currentStep += 1
        }
    }

    func goBack() {
        guard currentStep > 0 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(duration: 0.30)) {
            currentStep -= 1
        }
    }

    func complete(preferences: UserPreferences) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        preferences.hasCompletedOnboarding = true

        var grid = WidgetGridState()
        for (index, widget) in preferences.initialWidgetSlots.enumerated() where index < 4 {
            if let widget {
                grid.place(widget, at: index)
            }
        }

        if let data = try? JSONEncoder().encode(grid) {
            UserDefaults.standard.set(data, forKey: "brightmaps.widgetGridState.v2")
        }

        preferences.save()
    }
}
