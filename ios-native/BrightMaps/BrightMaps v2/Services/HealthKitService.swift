import Foundation
import HealthKit

@MainActor
final class HealthKitService {
    private let healthStore = HKHealthStore()
    private weak var navState: LiveNavState?
    private var sessionStartDate: Date?
    private var observerQueries: [HKObserverQuery] = []
    private var refreshTimer: Timer?
    private var hasRequestedAuthorization = false
    private var liveUpdatesActive = false
    private var isRefreshing = false

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func startLiveUpdates(navState: LiveNavState, sessionStartDate: Date) {
        self.navState = navState
        self.sessionStartDate = sessionStartDate
        if liveUpdatesActive { return }
        navState.healthKitAvailable = isAvailable

        guard isAvailable else {
            navState.healthKitAuthorized = false
            navState.healthKitStatusLabel = "Health unavailable"
            return
        }

        Task { [weak self] in
            guard let self else { return }
            await self.authorizeIfNeeded()
            guard self.navState?.healthKitAuthorized == true else { return }
            self.liveUpdatesActive = true
            await self.refreshMetrics()
            self.startObserverQueries()
            self.startRefreshTimer()
        }
    }

    func updateSessionStartDate(_ date: Date?) {
        sessionStartDate = date
    }

    func stopLiveUpdates() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        observerQueries.forEach { healthStore.stop($0) }
        observerQueries.removeAll()
        liveUpdatesActive = false
        hasRequestedAuthorization = false
        navState = nil
        sessionStartDate = nil
    }

    func logWaterIntake(ounces: Double) {
        guard ounces > 0, isAvailable else { return }

        Task { [weak self] in
            guard let self else { return }
            await self.authorizeIfNeeded()
            guard self.navState?.healthKitAuthorized == true else { return }
            do {
                try await self.writeWaterIntake(ounces: ounces)
                await self.refreshMetrics()
            } catch {
                self.navState?.healthKitStatusLabel = "Health write failed"
            }
        }
    }

    private func authorizeIfNeeded() async {
        guard !hasRequestedAuthorization else { return }
        hasRequestedAuthorization = true

        guard BrightMapsHealthStore.shared.authorizationGranted else {
            navState?.healthKitAuthorized = false
            navState?.healthKitStatusLabel = BrightMapsHealthStore.shared.authorizationRequested
                ? "Health permission needed"
                : "Add a Health widget to connect"
            WidgetDataBridge.writeHealthMetrics(stepsToday: 0, activeCaloriesToday: 0, authorized: false)
            hasRequestedAuthorization = false
            return
        }

        navState?.healthKitAuthorized = true
        navState?.healthKitStatusLabel = "Health connected"
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshMetrics()
            }
        }
    }

    private func startObserverQueries() {
        guard observerQueries.isEmpty else { return }

        let identifiers: [HKQuantityTypeIdentifier] = [
            .activeEnergyBurned,
            .heartRate,
            .dietaryWater,
            .stepCount,
            .distanceWalkingRunning,
            .appleExerciseTime,
            .appleStandTime,
            .bodyMass
        ]

        for type in identifiers.compactMap({ HKQuantityType.quantityType(forIdentifier: $0) }) {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, _ in
                Task { @MainActor [weak self] in
                    await self?.refreshMetrics()
                    completion()
                }
            }
            healthStore.execute(query)
            observerQueries.append(query)
            healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }

    private func refreshMetrics() async {
        guard !isRefreshing, let navState else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let sessionStart = sessionStartDate ?? navState.sessionStartDate ?? now

        async let activeEnergyToday = cumulativeQuantity(.activeEnergyBurned, unit: .kilocalorie(), from: startOfDay, to: now)
        async let activeEnergySession = cumulativeQuantity(.activeEnergyBurned, unit: .kilocalorie(), from: sessionStart, to: now)
        async let waterToday = cumulativeQuantity(.dietaryWater, unit: .fluidOunceUS(), from: startOfDay, to: now)
        async let stepsToday = cumulativeQuantity(.stepCount, unit: .count(), from: startOfDay, to: now)
        async let walkingDistanceToday = cumulativeQuantity(.distanceWalkingRunning, unit: .mile(), from: startOfDay, to: now)
        async let exerciseToday = cumulativeQuantity(.appleExerciseTime, unit: .minute(), from: startOfDay, to: now)
        async let exerciseSession = cumulativeQuantity(.appleExerciseTime, unit: .minute(), from: sessionStart, to: now)
        async let standToday = cumulativeQuantity(.appleStandTime, unit: .minute(), from: startOfDay, to: now)
        async let latestHeartRate = latestQuantity(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()))
        async let bodyMass = latestQuantity(.bodyMass, unit: HKUnit.gramUnit(with: .kilo))

        let activeToday = await activeEnergyToday
        let activeSession = await activeEnergySession
        let water = await waterToday
        let steps = await stepsToday
        let distance = await walkingDistanceToday
        let exercise = await exerciseToday
        let sessionExercise = await exerciseSession
        let stand = await standToday
        let heartRate = await latestHeartRate
        let mass = await bodyMass

        navState.healthKitAvailable = true
        navState.healthKitAuthorized = true
        navState.healthKitStatusLabel = "Health connected"
        navState.healthKitActiveEnergyTodayCalories = Int(activeToday.rounded())
        navState.healthKitSessionActiveEnergyCalories = Int(activeSession.rounded())
        navState.healthKitWaterIntakeTodayOz = water
        navState.healthKitStepsToday = Int(steps.rounded())
        navState.healthKitWalkingDistanceMiles = distance
        navState.healthKitExerciseMinutesToday = Int(exercise.rounded())
        navState.healthKitSessionExerciseMinutes = Int(sessionExercise.rounded())
        navState.healthKitStandMinutesToday = Int(stand.rounded())
        WidgetDataBridge.writeHealthMetrics(
            stepsToday: navState.healthKitStepsToday,
            activeCaloriesToday: navState.healthKitActiveEnergyTodayCalories,
            authorized: true
        )

        if let mass, mass.value > 0 {
            navState.healthKitBodyMassKg = mass.value
        }

        if let heartRate, heartRate.value > 0 {
            navState.heartRateBPM = Int(heartRate.value.rounded())
            navState.healthKitLastHeartRateDate = heartRate.endDate
            let zone = heartRateZone(for: navState.heartRateBPM)
            navState.heartRateZone = zone.zone
            navState.heartRateZoneLabel = zone.label
        }

        if activeSession >= 1 {
            navState.caloriesBurned = max(navState.caloriesBurned, Int(activeSession.rounded()))
        }
        if sessionExercise >= 1 {
            navState.activeMinutes = max(navState.activeMinutes, Int(sessionExercise.rounded()))
        }
        if water > 0 {
            navState.hydrationTotalIntakeOz = max(navState.hydrationTotalIntakeOz, water)
        }
    }

    private func healthReadTypes() -> Set<HKObjectType> {
        let identifiers: [HKQuantityTypeIdentifier] = [
            .activeEnergyBurned,
            .heartRate,
            .dietaryWater,
            .stepCount,
            .distanceWalkingRunning,
            .appleExerciseTime,
            .appleStandTime,
            .bodyMass
        ]
        return Set(identifiers.compactMap { HKQuantityType.quantityType(forIdentifier: $0) as HKObjectType? })
    }

    private func healthShareTypes() -> Set<HKSampleType> {
        guard let water = HKQuantityType.quantityType(forIdentifier: .dietaryWater) else { return [] }
        return [water]
    }

    private func cumulativeQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        from startDate: Date,
        to endDate: Date
    ) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return 0 }
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: [.strictStartDate])

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, _ in
                let value = statistics?.sumQuantity()?.doubleValue(for: unit) ?? 0
                continuation.resume(returning: value)
            }
            healthStore.execute(query)
        }
    }

    private func latestQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) async -> (value: Double, endDate: Date)? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                guard let sample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: (sample.quantity.doubleValue(for: unit), sample.endDate))
            }
            healthStore.execute(query)
        }
    }

    private func writeWaterIntake(ounces: Double) async throws {
        guard let waterType = HKQuantityType.quantityType(forIdentifier: .dietaryWater) else { return }
        let quantity = HKQuantity(unit: .fluidOunceUS(), doubleValue: ounces)
        let sample = HKQuantitySample(type: waterType, quantity: quantity, start: Date(), end: Date())

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.save(sample) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func heartRateZone(for bpm: Int) -> (zone: Int, label: String) {
        guard bpm > 0 else { return (0, "") }
        let estimatedMaxHR = 190.0
        let fraction = Double(bpm) / estimatedMaxHR

        switch fraction {
        case ..<0.60:
            return (1, "recovery")
        case 0.60..<0.70:
            return (2, "fat burn")
        case 0.70..<0.80:
            return (3, "cardio")
        case 0.80..<0.90:
            return (4, "threshold")
        default:
            return (5, "peak")
        }
    }
}
