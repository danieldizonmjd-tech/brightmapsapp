import SwiftUI
import Combine

/// Drives the staggered first-run coach-mark tour. Each app phase (home, route
/// planning, live nav) runs its own short sequence the first time the user
/// reaches it, so guidance arrives in context rather than all up front.
@MainActor
final class TooltipCoordinator: ObservableObject {
    @Published var isActive = false
    @Published var currentStep: TooltipStep?
    @Published private(set) var phase: TooltipPhase = .initialLoad

    private var steps: [TooltipStep] = []
    private var pendingPhase: TooltipPhase?

    // MARK: Per-phase persistence (so each phase's tour shows once)

    private func seenKey(_ phase: TooltipPhase) -> String { "tooltipPhaseSeen.\(phase.rawValue)" }
    private func isPhaseSeen(_ phase: TooltipPhase) -> Bool { UserDefaults.standard.bool(forKey: seenKey(phase)) }
    private func markPhaseSeen(_ phase: TooltipPhase) { UserDefaults.standard.set(true, forKey: seenKey(phase)) }

    // MARK: Phase entry

    /// Called when the user reaches a part of the flow. Shows that phase's tour
    /// once, after a short settle delay, unless the whole tour was skipped.
    func enterPhase(_ phase: TooltipPhase, preferences: UserPreferences, delay: TimeInterval = 0.9) {
        // Hide a different phase that's still showing (without marking it seen,
        // so it can resume if the user returns to that screen).
        if isActive && self.phase != phase {
            isActive = false
            currentStep = nil
        }

        guard !preferences.hasCompletedTooltipTour, !isPhaseSeen(phase) else { return }
        if isActive && self.phase == phase { return }

        let phaseSteps = TooltipStep.steps(for: phase)
        guard !phaseSteps.isEmpty else { return }

        self.phase = phase
        self.steps = phaseSteps
        pendingPhase = phase

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard !preferences.hasCompletedTooltipTour, !self.isPhaseSeen(phase) else { return }
            guard self.pendingPhase == phase, self.phase == phase, !self.isActive else { return }
            withAnimation(.easeIn(duration: 0.3)) {
                self.currentStep = phaseSteps.first
                self.isActive = true
            }
        }
    }

    // MARK: Step progress

    var stepIndex: Int {
        guard let currentStep, let idx = steps.firstIndex(of: currentStep) else { return 0 }
        return idx
    }
    var stepCount: Int { steps.count }
    var isLastInPhase: Bool { stepIndex >= steps.count - 1 }

    func advance(preferences: UserPreferences) {
        guard isActive else { return }
        if isLastInPhase {
            finishPhase()
        } else {
            withAnimation(.spring(duration: 0.35, bounce: 0.05)) {
                currentStep = steps[stepIndex + 1]
            }
        }
    }

    // MARK: Dismissal

    /// "Skip tour" — ends the entire tour across all phases.
    func endTour(preferences: UserPreferences) {
        for phase in TooltipPhase.allCases { markPhaseSeen(phase) }
        preferences.hasCompletedTooltipTour = true
        preferences.save()
        withAnimation(.easeOut(duration: 0.25)) {
            isActive = false
            currentStep = nil
        }
    }

    private func finishPhase() {
        markPhaseSeen(phase)
        pendingPhase = nil
        withAnimation(.easeOut(duration: 0.25)) {
            isActive = false
            currentStep = nil
        }
    }

    /// Replay the whole tour from the start (Settings → "Replay tour").
    func replay(preferences: UserPreferences) {
        for phase in TooltipPhase.allCases {
            UserDefaults.standard.set(false, forKey: seenKey(phase))
        }
        preferences.hasCompletedTooltipTour = false
        preferences.save()
        isActive = false
        currentStep = nil
        enterPhase(.initialLoad, preferences: preferences, delay: 0.3)
    }
}
