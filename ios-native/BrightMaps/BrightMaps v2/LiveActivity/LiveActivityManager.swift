import ActivityKit
import Foundation
import os

@MainActor
final class LiveActivityManager {
    private let logger = Logger(subsystem: "BrightMaps", category: "LiveActivity")
    private var activity: Activity<BrightMapsActivityAttributes>?
    private var pushTokenTask: Task<Void, Never>?
    private var currentRoute: Route?

    var isActive: Bool {
        activity != nil
    }

    func startActivity(
        origin: String,
        destination: String,
        transportMode: String,
        navState: LiveNavState,
        route: Route? = nil,
        authToken: String? = nil
    ) {
        guard activity == nil,
              ActivityAuthorizationInfo().areActivitiesEnabled
        else { return }

        let mode = TravelMode(rawValue: transportMode) ?? .walking
        currentRoute = route
        let attributes = BrightMapsLiveActivityStateFactory.attributes(route: route, navState: navState, travelMode: mode)
        let state = BrightMapsLiveActivityStateFactory.contentState(from: navState, route: route)

        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(
                    state: state,
                    staleDate: Date().addingTimeInterval(60)
                ),
                pushType: .token
            )
            WidgetDataBridge.writeActiveNavigationState(state, attributes: attributes)
            registerPushTokenUpdates(routeID: attributes.routeId, authToken: authToken)
        } catch {
            logger.error("Failed to start Live Activity: \(error.localizedDescription)")
        }
    }

    func update(navState: LiveNavState) {
        guard let activity else { return }
        let state = BrightMapsLiveActivityStateFactory.contentState(from: navState, route: currentRoute)

        Task {
            await activity.update(
                ActivityContent(
                    state: state,
                    staleDate: Date().addingTimeInterval(60)
                )
            )
            WidgetDataBridge.writeActiveNavigationState(state, attributes: activity.attributes)
        }
    }

    func endActivity() {
        guard let activity else { return }

        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        pushTokenTask?.cancel()
        pushTokenTask = nil
        WidgetDataBridge.clearActiveNavigationState()
        self.activity = nil
        currentRoute = nil
    }

    private func registerPushTokenUpdates(routeID: String, authToken: String?) {
        pushTokenTask?.cancel()
        guard let activity else { return }
        pushTokenTask = Task { [weak self] in
            for await tokenData in activity.pushTokenUpdates {
                let token = tokenData.map { String(format: "%02x", $0) }.joined()
                do {
                    try await BrightMapsAPI.registerLiveActivityPushToken(
                        routeID: routeID,
                        activityID: activity.id,
                        pushToken: token,
                        authToken: authToken
                    )
                } catch {
                    await MainActor.run {
                        self?.logger.error("Live Activity token registration failed: \(error.localizedDescription)")
                    }
                }
            }
        }
    }
}
