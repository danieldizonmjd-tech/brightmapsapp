import Foundation
import HealthKit

extension Notification.Name {
    static let brightMapsHealthAuthorizationChanged = Notification.Name("brightmaps.healthAuthorizationChanged")
}

final class BrightMapsHealthStore {
    static let shared = BrightMapsHealthStore()

    let store = HKHealthStore()
    private static let authorizationGrantedKey = "brightmaps.healthKit.authorizationGranted"
    private static let authorizationRequestedKey = "brightmaps.healthKit.authorizationRequested"
    private static let widgetSuiteName = "group.com.brightmaps.app"

    private init() {}

    var authorizationGranted: Bool {
        UserDefaults.standard.bool(forKey: Self.authorizationGrantedKey)
    }

    var authorizationRequested: Bool {
        UserDefaults.standard.bool(forKey: Self.authorizationRequestedKey)
    }

    var canWriteWorkouts: Bool {
        store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }

    var canWriteWorkoutRoutes: Bool {
        store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized
    }

    /// Existing installs authorized before workout routes were added need one
    /// more user-initiated HealthKit sheet to decide the new write type.
    var authorizationNeedsUpdate: Bool {
        store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .notDetermined
    }

    static let readTypes: Set<HKObjectType> = {
        var types = Set<HKObjectType>()
        let identifiers: [HKQuantityTypeIdentifier] = [
            .heartRate,
            .activeEnergyBurned,
            .distanceWalkingRunning,
            .stepCount,
            .bodyMass,
            .height,
            .vo2Max,
            .dietaryWater,
            .appleExerciseTime,
            .appleStandTime
        ]
        identifiers
            .compactMap { HKQuantityType.quantityType(forIdentifier: $0) }
            .forEach { types.insert($0) }

        if let dateOfBirth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            types.insert(dateOfBirth)
        }

        return types
    }()

    static let writeTypes: Set<HKSampleType> = {
        var types: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute()
        ]

        [HKQuantityTypeIdentifier.dietaryWater]
        .compactMap { HKQuantityType.quantityType(forIdentifier: $0) }
        .forEach { types.insert($0) }

        return types
    }()

    /// Non-prompting compatibility entry point. HealthKit prompts must be
    /// triggered only from the navigation widget picker.
    func requestAuthorization() async -> Bool {
        authorizationGranted
    }

    func requestAuthorizationFromWidgetPicker() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }

        do {
            try await store.requestAuthorization(toShare: Self.writeTypes, read: Self.readTypes)
            persistAuthorization(granted: true)
            return true
        } catch {
            print("HealthKit auth failed: \(error)")
            persistAuthorization(granted: false)
            return false
        }
    }

    private func persistAuthorization(granted: Bool) {
        UserDefaults.standard.set(true, forKey: Self.authorizationRequestedKey)
        UserDefaults.standard.set(granted, forKey: Self.authorizationGrantedKey)
        let shared = UserDefaults(suiteName: Self.widgetSuiteName)
        shared?.set(granted, forKey: "widget_health_authorized")
        shared?.synchronize()
        NotificationCenter.default.post(name: .brightMapsHealthAuthorizationChanged, object: granted)
    }

    func readBodyMassKg() async -> Double? {
        await latestQuantity(.bodyMass, unit: .gramUnit(with: .kilo))
    }

    func readHeightCm() async -> Double? {
        await latestQuantity(.height, unit: .meterUnit(with: .centi))
    }

    func readDateOfBirth() -> DateComponents? {
        try? store.dateOfBirthComponents()
    }

    func readVO2Max() async -> Double? {
        await latestQuantity(.vo2Max, unit: HKUnit(from: "ml/kg*min"))
    }

    func writeWaterIntake(ounces: Double) async {
        guard ounces > 0,
              let type = HKQuantityType.quantityType(forIdentifier: .dietaryWater)
        else { return }

        let sample = HKQuantitySample(
            type: type,
            quantity: HKQuantity(unit: .fluidOunceUS(), doubleValue: ounces),
            start: Date(),
            end: Date()
        )

        do {
            try await store.save(sample)
        } catch {
            print("HealthKit water write failed: \(error)")
        }
    }

    private func latestQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: 1,
                sortDescriptors: sort
            ) { _, samples, _ in
                let value = (samples?.first as? HKQuantitySample)?
                    .quantity
                    .doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }
}
