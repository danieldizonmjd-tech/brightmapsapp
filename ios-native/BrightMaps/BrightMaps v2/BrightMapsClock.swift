import Foundation

/// Single choke point for "what time is it right now" across the app.
///
/// In Debug builds, returns LocalDebugConfig.simulatedDate when the
/// developer has set one (see SettingsView's Developer section) — this is
/// how day/night shade behavior, forecast windows, and any other
/// time-of-day-sensitive logic can be tested on-device without waiting for
/// the real clock to reach a given hour. Always the real Date() in Release
/// builds; LocalDebugConfig doesn't even exist outside Debug, so there is
/// no override path to accidentally ship.
enum BrightMapsClock {
    static var now: Date {
        #if DEBUG
        return LocalDebugConfig.simulatedDate ?? Date()
        #else
        return Date()
        #endif
    }
}
