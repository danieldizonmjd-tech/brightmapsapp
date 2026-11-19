import AVFoundation
import UIKit
import CoreLocation
import Combine

// MARK: - NavigationSimulator
@MainActor
final class NavigationSimulator: ObservableObject {
    @Published var currentStepIndex: Int = 0
    @Published var isArrived: Bool = false
    @Published var isSimulating: Bool = false
    @Published var distanceToNextTurn: CLLocationDistance = 0
    @Published var isOffRoute: Bool = false
    /// Fires once when the off-route threshold is exceeded; reset by caller via clearReroute().
    @Published var needsReroute: Bool = false

    private var steps: [RouteStep] = []
    private var travelMode: TravelMode = .walking
    private let speechSynthesizer = AVSpeechSynthesizer()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private var hasAnnouncedApproaching = false
    /// Consecutive GPS readings that placed the user off-route. Three in a row triggers reroute.
    private var offRouteCount = 0
    private let offRouteTriggerCount = 3
    private var offRouteDistanceLimit: CLLocationDistance = 60

    func start(steps: [RouteStep], offRouteLimit: CLLocationDistance = 60, travelMode: TravelMode = .walking) {
        self.steps = steps
        self.travelMode = travelMode
        self.offRouteDistanceLimit = offRouteLimit
        currentStepIndex = 0
        isArrived = false
        isSimulating = true
        isOffRoute = false
        needsReroute = false
        offRouteCount = 0
        hasAnnouncedApproaching = false
        distanceToNextTurn = CLLocationDistance(steps.first?.distanceMeters ?? 0)
        announceStep(at: 0, isInitial: true)
    }

    func stop() {
        speechSynthesizer.stopSpeaking(at: .immediate)
        isSimulating = false
    }

    /// Reset reroute state after a new route has been loaded.
    func clearReroute() {
        needsReroute = false
        isOffRoute = false
        offRouteCount = 0
    }

    /// Call every time the user's location updates during navigation.
    func updateLocation(_ location: CLLocation) {
        guard isSimulating, !steps.isEmpty, currentStepIndex < steps.count else { return }
        let currentStep = steps[currentStepIndex]

        let turnPoint = CLLocation(
            latitude: currentStep.coordinate.latitude,
            longitude: currentStep.coordinate.longitude
        )
        let dist = location.distance(from: turnPoint)
        distanceToNextTurn = dist

        // Pre-announce — 100 m for walking/cycling/transit
        let announceDistance: CLLocationDistance = 100
        let nearApproachDistance: CLLocationDistance = 20
        if dist < announceDistance && !hasAnnouncedApproaching && currentStepIndex + 1 < steps.count {
            hasAnnouncedApproaching = true
            let next = steps[currentStepIndex + 1]
            speak(approachAnnouncement(for: next, distance: dist))
        }

        // Advance step when near the turn point
        if dist < nearApproachDistance {
            offRouteCount = 0
            isOffRoute = false
            advanceStep()
            return
        }

        // Off-route detection: check distance from nearest point on ANY remaining step polyline.
        // This is more accurate than just checking the turn-point distance.
        let nearestDist = nearestDistanceToRemainingRoute(from: location)
        if nearestDist > offRouteDistanceLimit {
            offRouteCount += 1
            if offRouteCount >= offRouteTriggerCount && !needsReroute {
                isOffRoute = true
                needsReroute = true
                speak("Recalculating route.")
            }
        } else {
            // Decay counter to avoid false positives from momentary GPS drift
            if offRouteCount > 0 { offRouteCount -= 1 }
            if offRouteCount == 0 { isOffRoute = false }
        }
    }

    /// Minimum distance (metres) from `location` to any polyline point across all remaining steps.
    private func nearestDistanceToRemainingRoute(from location: CLLocation) -> CLLocationDistance {
        var best = CLLocationDistance.greatestFiniteMagnitude
        let remaining = steps.suffix(from: max(0, currentStepIndex))
        for step in remaining {
            let coords = step.polylineCoords.isEmpty ? [step.coordinate] : step.polylineCoords
            if coords.count == 1, let coord = coords.first {
                let d = location.distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude))
                if d < best { best = d }
                continue
            }
            for idx in 0..<(coords.count - 1) {
                let segmentDistance = distanceToSegment(
                    point: location.coordinate,
                    start: coords[idx],
                    end: coords[idx + 1]
                )
                if segmentDistance < best { best = segmentDistance }
            }
        }
        return best
    }

    private func advanceStep() {
        let next = currentStepIndex + 1
        if next >= steps.count {
            currentStepIndex = steps.count - 1
            isArrived = true
            stop()
            speak("You have arrived at your destination")
            return
        }
        hasAnnouncedApproaching = false
        currentStepIndex = next
        haptic.impactOccurred()
        announceStep(at: next, isInitial: false)
    }

    private func announceStep(at index: Int, isInitial: Bool) {
        guard index < steps.count else { return }
        let step = steps[index]
        let noteSuffix = step.comfortNote.map { ". \($0)" } ?? ""
        if isInitial {
            switch travelMode {
            case .walking:
                speak("Starting walk. \(step.instruction) \(step.streetName)\(noteSuffix)")
            case .bicycling:
                speak("Starting ride. \(step.instruction) \(step.streetName)\(noteSuffix)")
            case .transit:
                speak("Starting transit navigation. \(step.instruction) \(step.streetName)\(noteSuffix)")
            }
        } else {
            switch travelMode {
            case .walking, .bicycling:
                speak("\(step.instruction) \(step.streetName)\(noteSuffix)")
            case .transit:
                if let line = step.transitLineName, let stop = step.transitDepartureStop {
                    speak("Board the \(line) at \(stop)")
                } else if step.travelMode == "walking" {
                    speak("Walk to \(step.streetName)\(noteSuffix)")
                } else {
                    speak("\(step.instruction) \(step.streetName)\(noteSuffix)")
                }
            }
        }
    }

    private func approachAnnouncement(for step: RouteStep, distance: CLLocationDistance) -> String {
        let noteSuffix = step.comfortNote.map { ". \($0)" } ?? ""
        switch travelMode {
        case .walking:
            return "In \(Int(distance)) meters, \(step.instruction) \(step.streetName)\(noteSuffix)"
        case .bicycling:
            return "In \(Int(distance)) meters, \(step.instruction) \(step.streetName)\(noteSuffix)"
        case .transit:
            if let line = step.transitLineName, let stop = step.transitDepartureStop {
                return "Board the \(line) at \(stop)"
            }
            return "In \(Int(distance)) meters, \(step.instruction)\(noteSuffix)"
        }
    }

    private func distanceToSegment(
        point: CLLocationCoordinate2D,
        start: CLLocationCoordinate2D,
        end: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        let earthRadius = 6_371_000.0
        let midLatitude = ((start.latitude + end.latitude) / 2).degreesToRadians
        let cosLatitude = cos(midLatitude)

        func projected(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(
                x: coordinate.longitude.degreesToRadians * earthRadius * cosLatitude,
                y: coordinate.latitude.degreesToRadians * earthRadius
            )
        }

        let p = projected(point)
        let a = projected(start)
        let b = projected(end)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return hypot(p.x - a.x, p.y - a.y)
        }

        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        let projectedPoint = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - projectedPoint.x, p.y - projectedPoint.y)
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.50
        utterance.pitchMultiplier = 1.0
        speechSynthesizer.speak(utterance)
    }
}

private extension Double {
    var degreesToRadians: Double { self * .pi / 180 }
}
