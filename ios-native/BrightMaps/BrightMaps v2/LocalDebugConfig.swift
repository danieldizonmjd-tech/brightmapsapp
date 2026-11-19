import Foundation

#if DEBUG
enum LocalDebugConfig {
    // Leave nil to use the deployed Railway backend in Debug builds.
    // Set to a reachable local server URL only when actively running one.
    static let backendURLOverride: String? = nil

    // Set to .paid to open BrightMaps Pro gates in local Debug builds.
    // Use nil to test real StoreKit entitlement behavior.
    static let forcedUserTier: UserTier? = nil

    // Set a value to test trial banners and expiry states.
    static let simulatedTrialDaysElapsed: Int? = nil

    // Runtime-mutable (unlike the compile-time `let`s above) so the
    // Developer section in Settings can change it without a rebuild — see
    // SettingsView's "Simulate Time" control. Read through BrightMapsClock,
    // never directly, so both Debug and Release code can call
    // BrightMapsClock.now unconditionally. nil = use the real device clock.
    static var simulatedDate: Date? = nil
}
#endif
