import BackgroundTasks
import Foundation

final class BackgroundSessionManager {
    static let navigationTaskId = "app.brightmaps.navigation.background"
    static let weatherTaskId = "app.brightmaps.weather.refresh"

    static func registerHandlers() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: navigationTaskId, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleNavigationBackgroundTask(processingTask)
        }

        BGTaskScheduler.shared.register(forTaskWithIdentifier: weatherTaskId, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleWeatherRefreshTask(refreshTask)
        }
    }

    static func scheduleNavigationTask() {
        let request = BGProcessingTaskRequest(identifier: navigationTaskId)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date()

        try? BGTaskScheduler.shared.submit(request)
    }

    static func scheduleWeatherRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: weatherTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)

        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handleNavigationBackgroundTask(_ task: BGProcessingTask) {
        task.expirationHandler = {
            scheduleNavigationTask()
        }

        scheduleNavigationTask()
        task.setTaskCompleted(success: true)
    }

    private static func handleWeatherRefreshTask(_ task: BGAppRefreshTask) {
        task.expirationHandler = {
            task.setTaskCompleted(success: false)
        }

        NotificationCenter.default.post(name: .backgroundWeatherRefresh, object: nil)
        scheduleWeatherRefresh()
        task.setTaskCompleted(success: true)
    }
}

extension Notification.Name {
    static let backgroundWeatherRefresh = Notification.Name("brightmaps.backgroundWeatherRefresh")
}
