import Foundation
import Observation

@Observable
@MainActor
final class ComfortProfileViewModel {
    var profile = ComfortProfile()
    private(set) var statusLabel = "Tune BrightMaps to you"
    private(set) var isSaving = false
    private(set) var errorMessage: String?

    func load(authToken: String? = nil) async {
        guard FeatureGate.isEnabled(.comfortProfile) else { return }
        do {
            let response = try await withTimeout(seconds: 1.2) {
                try await BrightMapsAPI.fetchComfortProfile(authToken: authToken)
            }
            profile = response.profile
            statusLabel = response.statusLabel
        } catch {
            errorMessage = nil
        }
    }

    func save(authToken: String? = nil) async {
        guard FeatureGate.isEnabled(.comfortProfile) else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let response = try await BrightMapsAPI.saveComfortProfile(profile, authToken: authToken)
            profile = response.profile
            statusLabel = response.statusLabel
        } catch {
            errorMessage = "Could not save your comfort profile."
        }
    }

    private func withTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw CancellationError()
            }

            guard let result = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return result
        }
    }
}
