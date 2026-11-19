import AVFoundation
import UIKit

// MARK: - NavigationSimulator
@MainActor
final class NavigationSimulator: ObservableObject {
    @Published var isSimulating: Bool = false
    @Published var currentStepIndex: Int = 0
    @Published var isArrived: Bool = false

    private(set) var steps: [RouteStep] = []
    private var timer: Timer?
    private let speechSynthesizer = AVSpeechSynthesizer()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    func start(steps: [RouteStep]) {
        self.steps = steps
        currentStepIndex = 0
        isArrived = false
        isSimulating = true
        announceCurrentStep()
        scheduleTimer()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        speechSynthesizer.stopSpeaking(at: .immediate)
        isSimulating = false
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.advanceStep()
            }
        }
    }

    private func advanceStep() {
        guard isSimulating, !steps.isEmpty else { return }
        let next = currentStepIndex + 1
        if next >= steps.count {
            currentStepIndex = steps.count - 1
            isArrived = true
            stop()
            return
        }
        currentStepIndex = next
        haptic.impactOccurred()
        announceCurrentStep()
    }

    private func announceCurrentStep() {
        guard currentStepIndex < steps.count else { return }
        let step = steps[currentStepIndex]
        let text = "\(step.instruction) \(step.streetName)"
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.05
        speechSynthesizer.speak(utterance)
    }
}
