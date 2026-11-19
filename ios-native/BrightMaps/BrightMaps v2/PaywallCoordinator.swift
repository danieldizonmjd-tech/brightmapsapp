import Observation

@Observable
final class PaywallCoordinator {
    static let shared = PaywallCoordinator()

    var isPresented = false

    private init() {}

    func present() {
        isPresented = true
    }
}
