import Combine
import CoreLocation
import SwiftUI
import UIKit

final class TransitNavigationSession: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum State: String {
        case idle
        case walkingToStation
        case approachingStation
        case boarding
        case onTransit
        case approachingTransfer
        case approachingDestination
        case alighting
        case walkingToDestination
        case arrived
    }

    enum ExpandedCondition: Identifiable {
        case aqi
        case pollen
        case heat

        var id: String {
            switch self {
            case .aqi: return "aqi"
            case .pollen: return "pollen"
            case .heat: return "heat"
            }
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var currentLegIndex = 0
    @Published private(set) var nextInstruction = "Start when you're ready"
    @Published private(set) var nextTransitEvent = "We'll keep the next train or bus in view"
    @Published private(set) var offRouteBanner: String?
    @Published var expandedCondition: ExpandedCondition?

    let route: TransitRoute
    var onRerouteNeeded: ((CLLocationCoordinate2D) -> Void)?

    private let locationManager = CLLocationManager()
    private var offRouteStartedAt: Date?
    private var transitLegStartedAt: Date?

    init(route: TransitRoute) {
        self.route = route
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        updateCopyForCurrentLeg()
    }

    func start() {
        state = firstLegIsTransit ? .boarding : .walkingToStation
        currentLegIndex = 0
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
        updateCopyForCurrentLeg()
    }

    func stop() {
        locationManager.stopUpdatingLocation()
        state = .idle
    }

    func advanceLeg() {
        guard currentLegIndex + 1 < route.legs.count else {
            arrive()
            return
        }
        currentLegIndex += 1
        let leg = currentLeg
        if leg.legType == "transit" {
            state = .onTransit
            transitLegStartedAt = Date()
        } else if currentLegIndex == route.legs.count - 1 {
            state = .walkingToDestination
        } else {
            state = .walkingToStation
        }
        updateCopyForCurrentLeg()
    }

    func arrive() {
        state = .arrived
        locationManager.stopUpdatingLocation()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        nextInstruction = "You're here"
        nextTransitEvent = "Nice arrival"
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        updateState(for: location)
    }

    private func updateState(for location: CLLocation) {
        guard state != .idle, state != .arrived else { return }
        let leg = currentLeg
        let coords = leg.coordinates
        if leg.legType == "transit" {
            updateTransitProgress()
            return
        }
        guard let end = coords.last else { return }
        let distanceToLegEnd = location.distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        if distanceToLegEnd < 30 {
            state = leg.legType == "walk" || leg.legType == "bike" ? .boarding : state
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            nextTransitEvent = currentLegIndex + 1 < route.legs.count ? "Board here" : "You're almost there"
        } else if distanceToLegEnd < 150 {
            if state == .walkingToStation {
                state = .approachingStation
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                nextTransitEvent = "Your station is ahead"
            }
        }
        checkOffRoute(location: location, coordinates: coords)
    }

    private func updateTransitProgress() {
        guard let detail = currentLeg.transitDetail else { return }
        let seconds = max(60, TransitRoute.seconds(fromLabel: currentLeg.durationLabel))
        let elapsed = Date().timeIntervalSince(transitLegStartedAt ?? Date())
        let fraction = min(1.0, max(0.0, elapsed / Double(seconds)))
        let remainingStops = max(0, Int(Double(detail.stopCount) * (1.0 - fraction)).roundedInt)
        if remainingStops <= 2 && state == .onTransit {
            state = .alighting
            UIImpactFeedbackGenerator(style: remainingStops <= 1 ? .medium : .light).impactOccurred()
        }
        if fraction >= 0.98 {
            advanceLeg()
        }
    }

    private func checkOffRoute(location: CLLocation, coordinates: [CLLocationCoordinate2D]) {
        guard !coordinates.isEmpty else { return }
        let closest = coordinates
            .map { location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) }
            .min() ?? 0
        if closest > 200 {
            if offRouteStartedAt == nil {
                offRouteStartedAt = Date()
            }
            if let started = offRouteStartedAt, Date().timeIntervalSince(started) > 15 {
                offRouteBanner = "Looks like you went a different way — finding new routes"
                onRerouteNeeded?(location.coordinate)
                offRouteStartedAt = nil
            }
        } else {
            offRouteStartedAt = nil
            offRouteBanner = nil
        }
    }

    private func updateCopyForCurrentLeg() {
        let leg = currentLeg
        if let detail = leg.transitDetail {
            currentLegIndex = max(0, min(currentLegIndex, route.legs.count - 1))
            nextInstruction = "\(detail.stopCountLabel). Exit at \(detail.arrivalStopName)"
            nextTransitEvent = detail.departureTimeLabel.isEmpty ? "Board \(detail.lineName)" : "\(detail.lineName) · Departs at \(detail.departureTimeLabel)"
        } else {
            nextInstruction = leg.navigationSteps?.first?.instruction ?? (leg.legType == "bike" ? "Ride to the station" : "Walk to the station")
            nextTransitEvent = nextTransitSummary
        }
    }

    var currentLegTitle: String {
        if let detail = currentLeg.transitDetail {
            return "\(detail.vehicleType) \(detail.lineName) toward \(detail.headsign.isEmpty ? detail.arrivalStopName : detail.headsign)"
        }
        if currentLeg.legType == "bike" { return "Bike to the next stop" }
        return currentLegIndex == route.legs.count - 1 ? "Walk to your destination" : "Walk to the station"
    }

    var estimatedStopsRemainingLabel: String {
        guard let detail = currentLeg.transitDetail else { return "About one step left" }
        let seconds = max(60, TransitRoute.seconds(fromLabel: currentLeg.durationLabel))
        let elapsed = Date().timeIntervalSince(transitLegStartedAt ?? Date())
        let remaining = max(0, Int(Double(detail.stopCount) * (1.0 - min(1.0, elapsed / Double(seconds)))).roundedInt)
        if remaining == 1 { return "About 1 stop remaining" }
        return "About \(remaining) stops remaining"
    }

    var exitStopLabel: String {
        guard let detail = currentLeg.transitDetail else { return "" }
        return "Exit at \(detail.arrivalStopName)"
    }

    var nextWalkingLegLabel: String {
        guard let next = route.legs.dropFirst(currentLegIndex + 1).first(where: { $0.legType != "transit" }) else {
            return "Destination is close"
        }
        return "Next: \(next.durationLabel) to destination"
    }

    private var currentLeg: TransitLeg {
        guard route.legs.indices.contains(currentLegIndex) else { return route.legs.first ?? TransitMockData.oneTransfer.legs[0] }
        return route.legs[currentLegIndex]
    }

    private var firstLegIsTransit: Bool {
        route.legs.first?.legType == "transit"
    }

    private var nextTransitSummary: String {
        guard let next = route.legs.dropFirst(currentLegIndex + 1).first(where: { $0.legType == "transit" })?.transitDetail else {
            return "Stay with the route"
        }
        return next.departureTimeLabel.isEmpty
            ? "\(next.lineName) is next"
            : "\(next.lineName) · Departs at \(next.departureTimeLabel)"
    }
}

private extension TransitRoute {
    static func seconds(fromLabel label: String) -> Int {
        let numbers = label.split { !$0.isNumber }.compactMap { Int($0) }
        return max(60, (numbers.first ?? 1) * 60)
    }
}

private extension Int {
    var roundedInt: Int { self }
}

private extension Double {
    var roundedInt: Int { Int(rounded()) }
}
