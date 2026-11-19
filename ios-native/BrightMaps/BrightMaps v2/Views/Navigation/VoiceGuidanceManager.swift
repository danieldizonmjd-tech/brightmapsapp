import AVFoundation
import CoreLocation
import UIKit

// MARK: - VoiceGuidanceManager
@Observable
final class VoiceGuidanceManager {
    var isMuted: Bool {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: Self.mutedDefaultsKey)
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var lastSpokenStepIndex: Int = -1
    private var lastSpokenTrigger: String = ""
    private var lastSpokenAt: Date = .distantPast
    private var lastSpokenPriority: Int = 0

    // Trigger distances (meters)
    private let farTrigger: CLLocationDistance = 300
    private let closeTrigger: CLLocationDistance = 50
    private let atTurnTrigger: CLLocationDistance = 10
    private static let mutedDefaultsKey = "voiceGuidanceMuted"

    init() {
        isMuted = UserDefaults.standard.bool(forKey: Self.mutedDefaultsKey)
        configureInterruptionHandling()
    }

    func update(step: RouteStep, distanceToTurn: CLLocationDistance, stepIndex: Int) {
        guard !isMuted else { return }

        // New step — reset triggers
        if stepIndex != lastSpokenStepIndex {
            lastSpokenStepIndex = stepIndex
            lastSpokenTrigger = ""
            lastSpokenPriority = 0
        }

        // Far trigger
        if distanceToTurn <= farTrigger && distanceToTurn > closeTrigger && lastSpokenTrigger != "far" {
            let distText = formattedSpokenDistance(distanceToTurn)
            let instruction = buildInstruction(step: step, prefix: "In \(distText),")
            speak(instruction, priority: 1)
            lastSpokenTrigger = "far"
        }

        // Close trigger
        if distanceToTurn <= closeTrigger && distanceToTurn > atTurnTrigger && lastSpokenTrigger != "close" {
            let distText = formattedSpokenDistance(distanceToTurn)
            let instruction = buildInstruction(step: step, prefix: "In \(distText),")
            speak(instruction, priority: 2)
            lastSpokenTrigger = "close"
        }

        // At turn trigger
        if distanceToTurn <= atTurnTrigger && lastSpokenTrigger != "at" {
            let instruction = buildInstruction(step: step, prefix: nil)
            speak(instruction, priority: 3)
            lastSpokenTrigger = "at"
        }
    }

    func speakShadeTransition(entering: Bool) {
        guard !isMuted else { return }
        if entering {
            speak("Entering shaded area.", priority: 2)
        } else {
            speak("Leaving shaded area. Direct sun ahead.", priority: 2)
        }
    }

    func speakArrival(destinationName: String) {
        guard !isMuted else { return }
        speak("You have arrived at \(destinationName).", priority: 4)
    }

    // MARK: - Private

    private func buildInstruction(step: RouteStep, prefix: String?) -> String {
        let instruction = decodedHTML(step.instruction)
        let spokenInstruction: String
        if !instruction.isEmpty {
            spokenInstruction = instruction
        } else {
            spokenInstruction = fallbackInstruction(for: step)
        }
        guard let prefix, !prefix.isEmpty else { return spokenInstruction }
        return "\(prefix) \(spokenInstruction)"
    }

    private func fallbackInstruction(for step: RouteStep) -> String {
        let action: String
        switch step.maneuver {
        case .straight:        action = "Continue straight"
        case .turnLeft:        action = "Turn left"
        case .turnRight:       action = "Turn right"
        case .turnSlightLeft:  action = "Turn slightly left"
        case .turnSlightRight: action = "Turn slightly right"
        case .turnSharpLeft:   action = "Turn sharp left"
        case .turnSharpRight:  action = "Turn sharp right"
        case .uturnLeft, .uturnRight: action = "Make a U-turn"
        case .rampLeft:        action = "Take the ramp on the left"
        case .rampRight:       action = "Take the ramp on the right"
        case .merge:           action = "Merge"
        case .forkLeft:        action = "Keep left at the fork"
        case .forkRight:       action = "Keep right at the fork"
        case .roundaboutLeft, .roundaboutRight: action = "Enter the roundabout"
        case .ferry:           action = "Take the ferry"
        case .arrive:          action = "You have arrived"
        case .depart:          action = "Start your route"
        case .unknown:         action = "Continue"
        }

        let street = step.streetName.trimmingCharacters(in: .whitespacesAndNewlines)
        return street.isEmpty ? action : "\(action) onto \(street)"
    }

    private func formattedSpokenDistance(_ meters: CLLocationDistance) -> String {
        let feet = meters * 3.28084
        if feet < 1000 {
            let rounded = Int((feet / 50).rounded()) * 50
            return "\(max(50, rounded)) feet"
        }
        let miles = meters / 1609.34
        return String(format: "%.1f miles", miles)
    }

    private func speak(_ text: String, priority: Int) {
        let now = Date()
        if now.timeIntervalSince(lastSpokenAt) < 3, priority <= lastSpokenPriority {
            return
        }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = 0.9
        utterance.prefersAssistiveTechnologySettings = true

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return
        }

        synthesizer.speak(utterance)
        lastSpokenAt = now
        lastSpokenPriority = priority
    }

    private func decodedHTML(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let decoded = try? NSAttributedString(
                data: data,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
              ).string else {
            return trimmed
        }
        return decoded
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func configureInterruptionHandling() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
            switch type {
            case .began:
                self.synthesizer.stopSpeaking(at: .immediate)
            case .ended:
                break
            @unknown default:
                break
            }
        }
    }
}
