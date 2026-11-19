import CoreLocation
import Combine
import HealthKit

@MainActor
final class WorkoutSessionManager: NSObject, ObservableObject {
    private let healthStore = BrightMapsHealthStore.shared.store
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var startDate: Date?
    private var activityType: HKWorkoutActivityType = .walking
    private var insertedLocationCount = 0
    private var pendingInsertions = 0
    private var isFinishing = false

    func startWorkout(activityType: HKWorkoutActivityType = .walking) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        guard BrightMapsHealthStore.shared.canWriteWorkouts else { return }
        guard startDate == nil, !isFinishing else { return }

        self.activityType = activityType
        startDate = Date()
        insertedLocationCount = 0
        pendingInsertions = 0
        routeBuilder = BrightMapsHealthStore.shared.canWriteWorkoutRoutes
            ? HKWorkoutRouteBuilder(healthStore: healthStore, device: nil)
            : nil
    }

    func addRouteLocation(_ location: CLLocation) {
        guard location.horizontalAccuracy > 0,
              location.horizontalAccuracy < 50,
              abs(location.timestamp.timeIntervalSinceNow) < 120
        else { return }

        guard let routeBuilder, !isFinishing else { return }
        pendingInsertions += 1
        routeBuilder.insertRouteData([location]) { [weak self] success, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingInsertions = max(0, self.pendingInsertions - 1)
                if success {
                    self.insertedLocationCount += 1
                } else if let error {
                    print("RouteBuilder insert error: \(error)")
                }
            }
        }
    }

    func endWorkout(totalCalories: Double, totalDistanceMeters: Double) async -> HKWorkout? {
        guard startDate != nil, !isFinishing else { return nil }
        isFinishing = true

        // Give any location insertion already handed to HealthKit a brief
        // opportunity to complete before deciding whether a route exists.
        let insertionDeadline = Date().addingTimeInterval(1)
        while pendingInsertions > 0, Date() < insertionDeadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        let endDate = Date()
        let sampleStart = startDate ?? endDate

        let calories = totalCalories > 0
            ? HKQuantity(unit: .kilocalorie(), doubleValue: totalCalories)
            : nil
        let distance = totalDistanceMeters > 0
            ? HKQuantity(unit: .meter(), doubleValue: totalDistanceMeters)
            : nil
        let workout = HKWorkout(
            activityType: activityType,
            start: sampleStart,
            end: endDate,
            workoutEvents: nil,
            totalEnergyBurned: calories,
            totalDistance: distance,
            metadata: [
                HKMetadataKeyIndoorWorkout: false
            ]
        )

        do {
            try await save(workout)
            if insertedLocationCount > 0 {
                try await finishRoute(with: workout)
            }
            reset()
            return workout
        } catch {
            print("Failed to finish HKWorkout: \(error)")
            reset()
            return nil
        }
    }

    func pauseWorkout() {}

    func resumeWorkout() {}

    func discardWorkout() {
        guard !isFinishing else { return }
        reset()
    }

    private func save(_ workout: HKWorkout) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.save(workout) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: CocoaError(.fileWriteUnknown))
                }
            }
        }
    }

    private func finishRoute(with workout: HKWorkout) async throws {
        guard let routeBuilder else { return }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            routeBuilder.finishRoute(with: workout, metadata: nil) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func reset() {
        routeBuilder = nil
        startDate = nil
        activityType = .walking
        insertedLocationCount = 0
        pendingInsertions = 0
        isFinishing = false
    }
}
