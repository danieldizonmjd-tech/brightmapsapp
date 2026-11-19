import SwiftUI

// MARK: - Brand Palette
extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch h.count {
        case 3:  (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:  (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:  (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB, red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255, opacity: Double(a)/255)
    }

    // Greens
    static let forestGreen    = Color(hex: "1B4332")
    static let sageGreen      = Color(hex: "8BAF6B")

    // Amber
    static let brightAmber    = Color(hex: "E8A435")

    // Blue
    static let skyBlue        = Color(hex: "5EACD3")

    // Neutrals
    static let warmIvory      = Color(hex: "F8F4ED")
    static let deepNavy       = Color(hex: "0F1E2E")
    static let slateBlue      = Color(hex: "1E3A5F")

    // Semantic
    static let dangerRed      = Color(hex: "EF4444")
    static let safeGreen      = Color(hex: "10B981")
    static let warningAmber   = Color(hex: "F59E0B")

    // Adaptive surfaces
    static let sheetBackground = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.09, green: 0.12, blue: 0.16, alpha: 1)
            : UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1)
    })

    static let cardBackground = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1)
            : .white
    })

    // Labels
    static let labelPrimary   = Color(UIColor.label)
    static let labelSecondary = Color(UIColor.secondaryLabel)
    static let labelTertiary  = Color(UIColor.tertiaryLabel)

    // Score bar gradient endpoints
    static let scoreBarLow    = Color(hex: "E8A435")
    static let scoreBarHigh   = Color(hex: "1B4332")

    // Dark-mode accents
    static let darkSurface    = Color(hex: "0F1E2E")
    static let darkCard       = Color(hex: "1A2D42")
    static let radialBleed    = Color(hex: "1B4332").opacity(0.3)
}

// MARK: - Spacing
struct Spacing {
    static let xs:  CGFloat = 4
    static let sm:  CGFloat = 8
    static let md:  CGFloat = 16
    static let lg:  CGFloat = 24
    static let xl:  CGFloat = 32
    static let xxl: CGFloat = 48
}

// MARK: - Radius
struct Radius {
    static let sm:   CGFloat = 10
    static let md:   CGFloat = 16
    static let lg:   CGFloat = 24
    static let xl:   CGFloat = 32
    static let pill: CGFloat = 999
}
