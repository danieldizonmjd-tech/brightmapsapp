import SwiftUI

// MARK: - Typography
// Font files (Fraunces + Plus Jakarta Sans variable fonts) must be added to the Xcode project
// and listed under "Fonts provided by application" in Info.plist.
extension Font {
    // Use family names so SwiftUI routes weight changes through the variable font axis
    // (avoids "Unable to update Font Descriptor's weight" warnings)
    private static let jakarta  = "Plus Jakarta Sans"
    private static let fraunces = "Fraunces"

    /// Oversized BrightMaps display heading.
    static let brightMega       = Font.custom(fraunces, size: 34, relativeTo: .largeTitle).weight(.black)
    /// Route-card metric display.
    static let brightMetric     = Font.custom(fraunces, size: 30, relativeTo: .largeTitle).weight(.black)
    /// Screen hero heading.
    static let brightHero       = Font.custom(fraunces, size: 27, relativeTo: .title).weight(.black)
    /// Display / hero heading.
    static let brightTitle      = Font.custom(fraunces, size: 26, relativeTo: .title).weight(.bold)
    /// Section heading.
    static let brightHeadline   = Font.custom(jakarta,  size: 19, relativeTo: .headline).weight(.bold)
    /// Subheading.
    static let brightSubhead    = Font.custom(jakarta,  size: 16, relativeTo: .subheadline).weight(.semibold)
    /// Body.
    static let brightBody       = Font.custom(jakarta,  size: 15, relativeTo: .body)
    /// Label.
    static let brightLabel      = Font.custom(jakarta,  size: 14, relativeTo: .callout)
    /// Small label.
    static let brightCaption    = Font.custom(jakarta,  size: 12, relativeTo: .caption).weight(.medium)
    /// Compact label.
    static let brightSmall      = Font.custom(jakarta,  size: 11, relativeTo: .caption).weight(.medium)
    /// Micro label — Plus Jakarta Sans, 11pt medium, all-caps intent
    static let brightMicro      = Font.custom(jakarta,  size: 11, relativeTo: .caption2).weight(.medium)
    /// Tiny label — Plus Jakarta Sans, 10pt medium (icon-adjacent metadata)
    static let brightTiny       = Font.custom(jakarta,  size: 10, relativeTo: .caption2).weight(.medium)
    /// Nano label — Plus Jakarta Sans, 9pt medium (densest data, SPF guides, etc.)
    static let brightNano       = Font.custom(jakarta,  size:  9, relativeTo: .caption2).weight(.medium)
    /// Navigation turn label.
    static let brightTurnLabel  = Font.custom(jakarta,  size: 22, relativeTo: .title2).weight(.bold)
    /// Navigation distance.
    static let brightDistance   = Font.custom(jakarta,  size: 15, relativeTo: .callout).weight(.medium)

    // MARK: - Semantic scale (design unification pass)
    // Fraunces = display/emotional, used sparingly. Jakarta = all functional UI.
    // Note: a `caption` token is intentionally absent — it would collide with
    // SwiftUI's built-in Font.caption; use `brightCaption` for that slot.

    /// Comfort score hero and big emotional moments.
    static let heroDisplay      = Font.custom(fraunces, size: 34, relativeTo: .largeTitle).weight(.bold)
    /// Screen-level titles on feature-heavy screens.
    static let sectionTitle     = Font.custom(fraunces, size: 22, relativeTo: .title2).weight(.semibold)
    /// Badge chip names only.
    static let badgeTitle       = Font.custom(fraunces, size: 14, relativeTo: .callout).weight(.medium)
    /// Card headers.
    static let cardTitle        = Font.custom(jakarta,  size: 17, relativeTo: .headline).weight(.semibold)
    /// Body copy.
    static let bodyRegular      = Font.custom(jakarta,  size: 15, relativeTo: .body)
    /// Emphasized body copy.
    static let bodyMedium       = Font.custom(jakarta,  size: 15, relativeTo: .body).weight(.medium)
    /// Emphasized captions.
    static let captionMedium    = Font.custom(jakarta,  size: 13, relativeTo: .caption).weight(.medium)
    /// ALL CAPS section labels.
    static let label            = Font.custom(jakarta,  size: 11, relativeTo: .caption2).weight(.semibold)
    /// CTA button text.
    static let buttonPrimary    = Font.custom(jakarta,  size: 16, relativeTo: .callout).weight(.semibold)
    /// Navigation HUD main line.
    static let hudPrimary       = Font.custom(jakarta,  size: 20, relativeTo: .title3).weight(.bold)
    /// Navigation HUD sub-line.
    static let hudSecondary     = Font.custom(jakarta,  size: 12, relativeTo: .caption).weight(.medium)

    static func navWidgetLabel(size: CGFloat = 10) -> Font {
        Font.custom(jakarta, size: size, relativeTo: .caption2).weight(.semibold)
    }

    static func navWidgetValue(size: CGFloat, weight: Font.Weight = .heavy) -> Font {
        Font.custom(jakarta, size: size, relativeTo: .largeTitle).weight(weight)
    }

    static func navWidgetSublabel(size: CGFloat = 11) -> Font {
        Font.custom(jakarta, size: size, relativeTo: .caption).weight(.medium)
    }
}

// MARK: - Font Loader
struct FontLoader {
    /// Fonts are registered by iOS through UIAppFonts in Info.plist.
    /// Keep this no-op shim for older call sites without double-registering fonts.
    static func registerFonts() {
    }
}
