import Foundation
import Observation
import StoreKit

enum UserTier: String, CaseIterable, Identifiable, Codable {
    case free
    case paid

    var id: String { rawValue }
}

@Observable
final class TierManager {

    #if DEBUG
    static var developerOverride: UserTier? = LocalDebugConfig.forcedUserTier
    #endif

    private(set) var currentTier: UserTier = .free
    private var transactionListener: Task<Void, Never>?

    static let shared = TierManager()

    private init() {
        transactionListener = listenForTransactions()
        Task { await refreshTier() }
    }

    deinit {
        transactionListener?.cancel()
    }

    var isPaid: Bool {
        #if DEBUG
        if let override = TierManager.developerOverride {
            return override == .paid
        }
        #endif

        if PurchaseManager.shared.isPro {
            return true
        }
        return currentTier == .paid
    }

    var headerValue: String {
        isPaid ? "pro" : UserTier.free.rawValue
    }

    @MainActor
    func refreshTier() async {
        #if DEBUG
        if let override = TierManager.developerOverride {
            currentTier = override
            return
        }
        #endif

        if PurchaseManager.shared.isPro {
            currentTier = .paid
            return
        }

        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil,
               (transaction.productType == .autoRenewable || transaction.productType == .nonConsumable) {
                // Persist the signed transaction here too, not just in
                // PurchaseManager — this loop can independently decide the
                // user is Pro (e.g. before PurchaseManager.updateProStatus()
                // has run) and without this, hasProAccess reports true on
                // device while every backend request goes out with no
                // X-App-Store-Transaction header, so the server can't verify
                // Pro and silently serves free-tier (empty Places results).
                UserDefaults.standard.set(
                    result.jwsRepresentation,
                    forKey: BrightMapsDeviceIdentity.signedTransactionKey
                )
                currentTier = .paid
                return
            }
        }
        currentTier = .free
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task {
            for await result in Transaction.updates {
                if case .verified = result {
                    await self.refreshTier()
                }
            }
        }
    }
}

enum BrightMapsSessionTracker {
    private static let countKey = "brightmaps_active_session_count"
    private static let dateKey = "brightmaps_active_session_date"

    static var activeSessionCount: Int {
        UserDefaults.standard.integer(forKey: countKey)
    }

    static func recordLaunchIfNeeded() {
        let defaults = UserDefaults.standard
        let today = Calendar.current.startOfDay(for: Date())
        let lastDate = defaults.object(forKey: dateKey) as? Date
        guard lastDate != today else { return }

        defaults.set(today, forKey: dateKey)
        defaults.set(activeSessionCount + 1, forKey: countKey)
    }
}
