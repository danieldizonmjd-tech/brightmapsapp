import Combine
import HealthKit

@MainActor
final class HealthKitManager: ObservableObject {
    private let store = BrightMapsHealthStore.shared.store
    private var heartRateObserverQuery: HKObserverQuery?
    private var heartRateSampleQuery: HKSampleQuery?
    private weak var navState: LiveNavState?

    func startSession(navState: LiveNavState) {
        self.navState = navState
        navState.healthKitAvailable = HKHealthStore.isHealthDataAvailable()
        let authorized = BrightMapsHealthStore.shared.authorizationGranted
        navState.healthKitAuthorized = authorized
        navState.healthKitStatusLabel = authorized ? "Health connected" : "Health access needed"
        guard authorized else { return }

        Task {
            await loadBodyData(into: navState)
            startHeartRateObserver()
            fetchLatestHeartRate()
        }
    }

    func stopSession() {
        if let query = heartRateObserverQuery {
            store.stop(query)
        }
        if let query = heartRateSampleQuery {
            store.stop(query)
        }
        heartRateObserverQuery = nil
        heartRateSampleQuery = nil
        navState = nil
    }

    private func loadBodyData(into navState: LiveNavState) async {
        if let kg = await BrightMapsHealthStore.shared.readBodyMassKg(), kg > 0 {
            navState.bodyWeightKg = kg
            navState.healthKitBodyMassKg = kg
        }

        if let cm = await BrightMapsHealthStore.shared.readHeightCm(), cm > 0 {
            navState.bodyHeightCm = cm
        }

        if let dob = BrightMapsHealthStore.shared.readDateOfBirth(),
           let birthDate = Calendar.current.date(from: dob) {
            let age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? navState.ageYears
            navState.ageYears = max(1, age)
        }

        if let vo2 = await BrightMapsHealthStore.shared.readVO2Max(), vo2 > 0 {
            navState.vo2MaxMlKgMin = vo2
        }
    }

    private func startHeartRateObserver() {
        guard heartRateObserverQuery == nil,
              let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate)
        else { return }

        let observer = HKObserverQuery(sampleType: heartRateType, predicate: nil) { [weak self] _, completion, error in
            guard error == nil else {
                completion()
                return
            }
            Task { @MainActor [weak self] in
                self?.fetchLatestHeartRate()
                completion()
            }
        }

        store.execute(observer)
        store.enableBackgroundDelivery(for: heartRateType, frequency: .immediate) { _, _ in }
        heartRateObserverQuery = observer
    }

    private func fetchLatestHeartRate() {
        guard let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }

        if let query = heartRateSampleQuery {
            store.stop(query)
        }

        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
        let query = HKSampleQuery(
            sampleType: heartRateType,
            predicate: nil,
            limit: 1,
            sortDescriptors: sort
        ) { [weak self] _, samples, _ in
            guard let sample = samples?.first as? HKQuantitySample else { return }
            let bpm = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))

            Task { @MainActor [weak self] in
                guard let self, let navState = self.navState else { return }
                navState.heartRateBPM = Int(bpm.rounded())
                navState.healthKitLastHeartRateDate = sample.endDate
                navState.heartRateZone = self.heartRateZone(bpm: bpm, navState: navState)
                navState.heartRateZoneLabel = self.zoneLabel(zone: navState.heartRateZone)
                navState.calorieBurnRatePerMin = self.calorieBurnRate(bpm: bpm, navState: navState)
            }
        }

        heartRateSampleQuery = query
        store.execute(query)
    }

    private func heartRateZone(bpm: Double, navState: LiveNavState) -> Int {
        let maxHR = max(120, 220 - navState.ageYears)
        let percentage = bpm / Double(maxHR)

        switch percentage {
        case ..<0.50: return 0
        case 0.50..<0.60: return 1
        case 0.60..<0.70: return 2
        case 0.70..<0.80: return 3
        case 0.80..<0.90: return 4
        default: return 5
        }
    }

    private func zoneLabel(zone: Int) -> String {
        switch zone {
        case 1: return "very light"
        case 2: return "fat burn"
        case 3: return "cardio"
        case 4: return "anaerobic"
        case 5: return "peak"
        default: return "resting"
        }
    }

    private func calorieBurnRate(bpm: Double, navState: LiveNavState) -> Double {
        let weight = navState.bodyWeightKg
        let age = Double(navState.ageYears)
        let kcalPerMin = (-55.0969 + (0.6309 * bpm) + (0.1988 * weight) + (0.2017 * age)) / 4.184
        return max(0, kcalPerMin)
    }
}
