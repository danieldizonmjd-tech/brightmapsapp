import Combine
import CoreMotion
import Foundation

enum DetectedActivityMode: String {
    case walking
    case running
    case cycling
    case automotive
    case unknown
}

@MainActor
final class MotionManager: ObservableObject {
    private let pedometer = CMPedometer()
    private let activityManager = CMMotionActivityManager()
    private let motionManager = CMMotionManager()
    private weak var navState: LiveNavState?

    func startMotionTracking(navState: LiveNavState) {
        self.navState = navState
        startPedometer()
        startActivityDetection()
        startDeviceMotion()
    }

    func stopMotionTracking() {
        pedometer.stopUpdates()
        activityManager.stopActivityUpdates()
        motionManager.stopDeviceMotionUpdates()
        navState = nil
    }

    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable() else { return }

        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            guard let data, error == nil else { return }
            Task { @MainActor [weak self] in
                guard let navState = self?.navState else { return }

                if CMPedometer.isCadenceAvailable(), let cadence = data.currentCadence {
                    navState.cadenceStepsPerMin = Int((cadence.doubleValue * 60).rounded())
                }

                if let pace = data.currentPace, pace.doubleValue > 0 {
                    let pedometerMPH = (1.0 / pace.doubleValue) * 2.23694
                    if navState.speedMPH < 3.0 || pedometerMPH < 3.0 {
                        navState.speedMPH = max(0, pedometerMPH)
                    }
                }

                navState.sessionStepCount = data.numberOfSteps.intValue
            }
        }
    }

    private func startActivityDetection() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }

        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity, activity.confidence != .low else { return }

            Task { @MainActor [weak self] in
                guard let navState = self?.navState else { return }

                let detectedMode: DetectedActivityMode
                if activity.walking {
                    detectedMode = .walking
                } else if activity.running {
                    detectedMode = .running
                } else if activity.cycling {
                    detectedMode = .cycling
                } else if activity.automotive {
                    detectedMode = .automotive
                } else {
                    detectedMode = .unknown
                }

                navState.detectedActivityMode = detectedMode
                navState.metValue = {
                    switch detectedMode {
                    case .walking: return 3.5
                    case .running: return 9.8
                    case .cycling: return 7.0
                    case .automotive: return 1.0
                    case .unknown: return navState.metValue
                    }
                }()
            }
        }
    }

    private func startDeviceMotion() {
        guard motionManager.isDeviceMotionAvailable else { return }

        motionManager.deviceMotionUpdateInterval = 1.0
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, error in
            guard let motion, error == nil else { return }

            Task { @MainActor [weak self] in
                guard let navState = self?.navState else { return }

                let pitchDeg = motion.attitude.pitch * 180 / .pi
                let adjustedPitchDeg = pitchDeg - 45
                let gradeFromMotion = tan(adjustedPitchDeg * .pi / 180) * 100

                if abs(gradeFromMotion) < 30 {
                    navState.currentGradePercent = navState.currentGradePercent * 0.7 + gradeFromMotion * 0.3
                }
            }
        }
    }
}
