import SwiftUI

// MARK: - Typography
// Font files (Fraunces + Plus Jakarta Sans) must be added to the Xcode project
// and listed under "Fonts provided by application" in Info.plist.
extension Font {
    /// Display / hero heading — Fraunces, 28pt
    static let brightTitle = Font.custom("Fraunces-SemiBold", size: 28, relativeTo: .title)
    /// Section heading — Plus Jakarta Sans, 20pt semibold
    static let brightHeadline = Font.custom("PlusJakartaSans-SemiBold", size: 20, relativeTo: .headline)
    /// Subheading — Plus Jakarta Sans, 16pt medium
    static let brightSubhead = Font.custom("PlusJakartaSans-Medium", size: 16, relativeTo: .subheadline)
    /// Body — Plus Jakarta Sans, 15pt regular
    static let brightBody = Font.custom("PlusJakartaSans-Regular", size: 15, relativeTo: .body)
    /// Small label — Plus Jakarta Sans, 13pt regular
    static let brightCaption = Font.custom("PlusJakartaSans-Regular", size: 13, relativeTo: .caption)
    /// Micro label — Plus Jakarta Sans, 11pt medium, all-caps intent
    static let brightMicro = Font.custom("PlusJakartaSans-Medium", size: 11, relativeTo: .caption2)
    /// Navigation turn label — Plus Jakarta Sans, 22pt semibold
    static let brightTurnLabel = Font.custom("PlusJakartaSans-SemiBold", size: 22, relativeTo: .title2)
    /// Navigation distance — Plus Jakarta Sans, 15pt regular
    static let brightDistance = Font.custom("PlusJakartaSans-Regular", size: 15, relativeTo: .callout)
}

// MARK: - Font Loader
struct FontLoader {
    /// Call once at app startup, e.g. inside BrightMapsApp.init().
    /// Font files must be present in the main bundle.
    static func registerFonts() {
        let fontNames = [
            "Fraunces-Regular",
            "Fraunces-SemiBold",
            "Fraunces-Bold",
            "PlusJakartaSans-Regular",
            "PlusJakartaSans-Medium",
            "PlusJakartaSans-SemiBold",
            "PlusJakartaSans-Bold"
        ]
        for name in fontNames {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
