import Foundation
import Observation

@Observable
final class TrialManager {

    static let shared = TrialManager()

    private let defaults = UserDefaults.standard
    private let trialStartKey = "brightmaps_trial_start"
    private let trialDurationDays = 3

    #if DEBUG
    static var simulatedDaysElapsed: Int? = LocalDebugConfig.simulatedTrialDaysElapsed
    #endif

    private init() {}

    var trialStartDate: Date? {
        defaults.object(forKey: trialStartKey) as? Date
    }

    var isTrialActive: Bool {
        // Introductory offers are StoreKit subscriptions. Local dates are not
        // an entitlement and must never unlock paid features.
        false
    }

    var isTrialExpired: Bool {
        false
    }

    var hasStartedTrial: Bool {
        trialStartDate != nil
    }

    var daysElapsed: Int {
        #if DEBUG
        if let simulated = TrialManager.simulatedDaysElapsed {
            return simulated
        }
        #endif
        guard let start = trialStartDate else { return 0 }
        return Calendar.current.dateComponents([.day], from: start, to: .now).day ?? 0
    }

    var daysRemaining: Int {
        max(0, trialDurationDays - daysElapsed)
    }

    var trialProgressFraction: Double {
        min(1.0, Double(daysElapsed) / Double(trialDurationDays))
    }

    func startTrialIfNeeded() {
        guard trialStartDate == nil else { return }
        defaults.set(Date(), forKey: trialStartKey)
    }

    var statusCopy: String {
        if TierManager.shared.isPaid {
            return "You're on BrightMaps Pro"
        }
        return "Try BrightMaps Pro free for 3 days"
    }
}
