import SwiftUI

enum WidgetLayoutMode: Equatable {
    case portrait
    case landscape
}

enum WidgetGridLayoutPreference: String, CaseIterable, Identifiable {
    case twoWide
    case twoHalf
    case fourNarrow
    case oneWide

    static var allCases: [WidgetGridLayoutPreference] {
        [.oneWide, .twoHalf]
    }

    var id: String { rawValue }

    init?(persistedValue: String) {
        switch persistedValue {
        case "twoWide", "twoSquare":
            self = .twoWide
        case "twoHalf", "twoCompact", "twoSmall":
            self = .twoHalf
        case "fourNarrow", "fourRectangle":
            self = .twoHalf
        case "oneWide":
            self = .oneWide
        default:
            return nil
        }
    }

    var label: String {
        switch self {
        case .twoWide: return "2 side by side"
        case .twoHalf: return "2 half"
        case .fourNarrow: return "4 narrow"
        case .oneWide: return "1 big"
        }
    }

    var visibleSlotCount: Int {
        switch self {
        case .twoWide, .twoHalf: return 2
        case .fourNarrow: return 2
        case .oneWide: return 1
        }
    }

    var columnCount: Int {
        switch self {
        case .twoWide, .twoHalf: return 2
        case .fourNarrow: return 2
        case .oneWide: return 1
        }
    }

    var widgetLayoutMode: WidgetLayoutMode {
        switch self {
        case .twoWide, .oneWide: return .landscape
        case .twoHalf, .fourNarrow: return .portrait
        }
    }

    func aspectRatio(for mode: WidgetLayoutMode) -> CGFloat {
        switch self {
        case .twoWide:
            return mode == .landscape ? 1.35 : 1.45
        case .twoHalf:
            return mode == .landscape ? 1.05 : 0.92
        case .fourNarrow:
            return mode == .landscape ? 0.90 : 0.72
        case .oneWide:
            return mode == .landscape ? 3.25 : 3.40
        }
    }
}

private struct HydrationDrinkLoggerKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var logHydrationDrink: () -> Void {
        get { self[HydrationDrinkLoggerKey.self] }
        set { self[HydrationDrinkLoggerKey.self] = newValue }
    }
}

extension Notification.Name {
    static let requestQuietReroute = Notification.Name("brightmaps.requestQuietReroute")
}
