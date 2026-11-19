import Foundation
import LocalAuthentication

enum BiometricAuthManager {
    static var isAvailable: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    static var displayName: String {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch context.biometryType {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        case .opticID:
            return "Optic ID"
        default:
            return "biometrics"
        }
    }

    static func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        try await withCheckedThrowingContinuation { continuation in
            var error: NSError?
            let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
                ? .deviceOwnerAuthenticationWithBiometrics
                : .deviceOwnerAuthentication
            context.evaluatePolicy(policy, localizedReason: reason) { success, authError in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: authError ?? NSError(
                        domain: "BrightMapsBiometrics",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Biometric sign in was cancelled."]
                    ))
                }
            }
        }
    }
}
