import Foundation
import Observation
import StoreKit

enum BrightMapsProduct: String, CaseIterable {
    case monthly = "com.brightmaps.app.monthly.pro"
    case annual = "com.brightmaps.app.annual.pro"
}

@Observable
@MainActor
final class SubscriptionManager {
    static let shared = SubscriptionManager()

    private(set) var products: [Product] = []
    private(set) var isPurchasing = false
    private(set) var purchaseError: String?
    private var transactionListener: Task<Void, Never>?

    private init() {
        transactionListener = listenForTransactions()
        Task {
            await loadProducts()
            await TierManager.shared.refreshTier()
        }
    }

    func loadProducts() async {
        do {
            products = try await Product.products(for: BrightMapsProduct.allCases.map(\.rawValue))
            products.sort { $0.id.contains("annual") && !$1.id.contains("annual") }
        } catch {
            purchaseError = "Could not load subscription options"
        }
    }

    func purchase(_ product: Product) async {
        isPurchasing = true
        purchaseError = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    await TierManager.shared.refreshTier()
                case .unverified:
                    purchaseError = "Purchase could not be verified"
                }
            case .userCancelled:
                break
            case .pending:
                purchaseError = "Purchase is pending approval"
            @unknown default:
                break
            }
        } catch {
            purchaseError = "Purchase failed — please try again"
        }
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await TierManager.shared.refreshTier()
        } catch {
            purchaseError = "Could not restore purchases"
        }
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task {
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await TierManager.shared.refreshTier()
                }
            }
        }
    }

    var subscriptionStatusDescription: String {
        if TierManager.shared.isPaid { return "BrightMaps Pro — active" }
        if TrialManager.shared.isTrialActive { return TrialManager.shared.statusCopy }
        return "Free plan — upgrade to unlock Pro"
    }
}
