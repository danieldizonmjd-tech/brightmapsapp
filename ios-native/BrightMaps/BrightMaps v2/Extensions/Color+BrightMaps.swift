import SwiftUI

// MARK: - Hex initialiser (Color)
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
}

// MARK: - Brand Palette
extension Color {
    static func adaptive(light: String, dark: String) -> Color {
        Color(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    static let brightMapsForest = Color(hex: "#1C3A2B")
    static let brightMapsAmber = Color(hex: "#D4A843")
    static let brightMapsOffWhite = Color.adaptive(light: "#F5F2EC", dark: "#06120C")

    // Greens
    static let forestGreen    = Color.adaptive(light: "#123D2B", dark: "#5DCAA5")
    static let forestGreenLight = Color.adaptive(light: "#1A6E3A", dark: "#8FDDB4")  // brand green for fills/CTAs
    static let canopyGreen    = Color(hex: "0B2F22")
    static let electricGreen  = Color(hex: "2FE38A")
    static let sageGreen      = Color(hex: "8FB79B")
    static let lightGreen     = Color(hex: "5EBF8A")   // score band 0.6–0.8

    // Amber
    static let brightAmber    = Color(hex: "D9A441")

    // Blue
    static let skyBlue        = Color(hex: "A8D5BA")
    static let pulseBlue      = Color(hex: "1E6BFF")
    static let aquaBlue       = Color(hex: "36D1DC")
    static let satelliteBlue  = Color(hex: "3E7DD4")   // map satellite tile label
    static let rainBlue       = Color(red: 0.4,  green: 0.6,  blue: 0.9)   // rain/drizzle icons
    static let stormBlue      = Color(red: 0.45, green: 0.55, blue: 0.95)  // thunderstorm icons

    // Neutrals
    static let warmIvory      = Color(hex: "F7FAF5")
    static let deepNavy       = Color(hex: "081C13")
    static let slateBlue      = Color(hex: "183A2A")

    // Map / terrain
    static let terrainGreen   = Color(red: 0.45, green: 0.65, blue: 0.30)  // terrain map type label

    // UV-specific (not semantic — UV uses its own scale)
    static let uvOrange       = Color(hex: "F97316")   // UV high (6–7)
    static let uvViolet       = Color(red: 0.6, green: 0.1, blue: 0.8)    // UV extreme (11+)

    // Semantic
    static let dangerRed      = Color(hex: "EF4444")
    static let signalRed      = Color(hex: "FF3B30")
    static let safeGreen      = Color(hex: "2D6A4F")
    static let warningAmber   = Color(hex: "F59E0B")

    // Adaptive surfaces
    static let sheetBackground = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(hex: "#06120C")
            : UIColor(red: 0.969, green: 0.980, blue: 0.961, alpha: 1)
    })

    static let cardBackground = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(hex: "#07150E")
            : .white
    })

    static let glassHighlight = Color.white.opacity(0.72)
    static let glassMist      = Color(hex: "E9FFF4").opacity(0.30)
    static let glassDepth     = Color(hex: "082217").opacity(0.22)

    // Labels
    static let labelPrimary   = Color.adaptive(light: "#1C3A2B", dark: "#F7FAF5")
    static let labelSecondary = Color.adaptive(light: "#4A6358", dark: "#B7C8BB")
    static let labelTertiary  = Color.adaptive(light: "#8FA396", dark: "#819285")

    // Score bar gradient endpoints
    static let scoreBarLow    = Color(hex: "D9A441")
    static let scoreBarHigh   = Color(hex: "123D2B")

    // Dark-mode accents
    static let darkSurface    = Color(hex: "081C13")
    static let darkCard       = Color(hex: "10281B")
    static let radialBleed    = Color(hex: "123D2B").opacity(0.34)

    // MARK: - Shade type tokens
    // Used on polyline segments, the shade strip, and the shade legend.
    static let shadeTree     = Color(hex: "#2D6A4F")   // tree canopy
    static let shadeBuilding = Color(hex: "#C68B2F")   // building shadow
    static let shadeCombined = Color(hex: "#3A7E8A")   // tree + building overlap
    static let shadeExposed  = Color(hex: "#E8D5A3")   // full sun
    static let shadeUnknown  = Color(hex: "#A8B5A0")   // no canopy data
    static let shadeNight    = Color(hex: "#4A5578")   // no sun exposure risk — distinct from tree/building/combined

    // MARK: - Navigation widget strip
    static let navStripBackground = Color(hex: "#0F1710")
    static let navComfortBg       = Color(hex: "#1C3A2B")
    static let navComfortValue    = Color(hex: "#9EE3B5")
    static let navShadeAheadBg    = Color(hex: "#2A1F08")
    static let navShadeAheadValue = Color(hex: "#F5C068")
    static let navUVBg            = Color(hex: "#2A1A00")
    static let navUVValue         = Color(hex: "#F5C068")
    static let navUVLow           = Color(hex: "#639922")
    static let navUVHigh          = Color(hex: "#E05A2B")
    static let navUVExtreme       = Color(hex: "#A32D2D")
    static let navStepsBg         = Color(hex: "#111A15")
    static let navStepsBar        = Color(hex: "#9EE3B5")
    static let navStepsCur        = Color(hex: "#D4A843")
    static let navHRBg            = Color(hex: "#1A0A0A")
    static let navHRNormal        = Color(hex: "#9EE3B5")
    static let navHRHigh          = Color(hex: "#E05A2B")
    static let navAQIBg           = Color(hex: "#0A1A12")
    static let navAQIGood         = Color(hex: "#639922")
    static let navAQIModerate     = Color(hex: "#D4A843")
    static let navAQISensitive    = Color(hex: "#E05A2B")
    static let navAQIUnhealthy    = Color(hex: "#A32D2D")
    static let navWindBg          = Color(hex: "#0A2229")
    static let navWindValue       = Color(hex: "#7FD4D4")
    static let navBikeBg          = Color(hex: "#0C2530")
    static let navBikeValue       = Color(hex: "#8ED8FF")
    static let navRideBg          = Color(hex: "#0C261B")
    static let navRideValue       = Color(hex: "#9EE3B5")
    static let navHumidBg         = Color(hex: "#1C1020")
    static let navHumidValue      = Color(hex: "#C49BE8")
    static let navHumidFill       = Color(hex: "#9B59B6")
    static let navPollenBg        = Color(hex: "#0E1A06")
    static let navPollenValue     = Color(hex: "#8DB344")
    static let navPollenText      = Color(hex: "#3B6D11")
    static let navElevBg          = Color(hex: "#1A1400")
    static let navElevClimb       = Color(hex: "#D4A843")
    static let navElevSteep       = Color(hex: "#E05A2B")
    static let navElevDescent     = Color(hex: "#9EE3B5")
    static let navCalBg           = Color(hex: "#1A0E00")
    static let navCalValue        = Color(hex: "#F5A623")

    // MARK: - Surface tokens
    static let surfacePrimary = Color.adaptive(light: "#F7F4EE", dark: "#06120C")  // warm off-white screen background
    static let surfaceCard    = Color.adaptive(light: "#FDFBF7", dark: "#07150E")  // card background
    static let surfaceDark    = Color(hex: "#111A15")  // near-black, green undertone

    // MARK: - Semantic text tokens
    static let textPrimary   = Color.adaptive(light: "#1C3A2B", dark: "#F7FAF5")
    static let textSecondary = Color.adaptive(light: "#4A6358", dark: "#B7C8BB")
    static let textMuted     = Color.adaptive(light: "#8FA396", dark: "#819285")
    static let textInverse   = Color(hex: "#F7F4EE")
    static let divider       = Color.adaptive(light: "#E2DDD6", dark: "#1B3325")
    static let proAccent     = Color(hex: "#D4A843")   // amber = Pro signal

    // MARK: - Map overlay tints (opacity baked in)
    static let mapShadeOverlay = Color(hex: "#2D6A4F").opacity(0.35)
    static let mapComfortHigh  = Color(hex: "#2D6A4F").opacity(0.40)
    static let mapComfortMid   = Color(hex: "#D4A843").opacity(0.35)
    static let mapComfortLow   = Color(hex: "#C0392B").opacity(0.30)
    static let mapHeatOverlay  = Color(hex: "#E05A2B").opacity(0.30)
    static let mapAQIOverlay   = Color(hex: "#9B59B6").opacity(0.25)

    // MARK: - Unified score → colour mapping
    /// Maps any 0–1 comfort score to a named brand color.
    /// Green (excellent) → light-green (good) → amber (moderate) → orange (fair) → red (poor).
    static func scoreColor(for score: Float) -> Color {
        switch score {
        case 0.8...1.0: return .safeGreen
        case 0.6..<0.8: return .lightGreen
        case 0.4..<0.6: return .brightAmber
        case 0.25..<0.4: return .warningAmber
        default:         return .dangerRed
        }
    }

    static func badgeBackground(_ hex: String) -> Color {
        Color(hex: hex).opacity(UITraitCollection.current.userInterfaceStyle == .dark ? 0.18 : 0.10)
    }

    static func badgeBorder(_ hex: String) -> Color {
        Color(hex: hex).opacity(UITraitCollection.current.userInterfaceStyle == .dark ? 0.35 : 0.25)
    }

    static func shadeTypeColor(_ shadeType: String?, shadePercent: Double? = nil) -> Color {
        if let shadePercent, shadePercent <= 15 { return Color(hex: "#F5F0D0").opacity(0.5) }
        switch shadeType?.lowercased() {
        case "tree", "canopy":
            return Color(hex: "#2D6A4F")
        case "building":
            return Color(hex: "#D4A843")
        case "combined", "mixed":
            return Color(hex: "#1A6E3A")
        case "exposed", "sun", "none":
            return Color(hex: "#F5F0D0").opacity(0.5)
        default:
            return Color(hex: "#2D6A4F")
        }
    }
}

// MARK: - UIColor named tokens for UIKit map bridge
// UIColor(hex:) is defined in BrightMapsMapView.swift — do not redeclare here.
extension UIColor {
    // Score tiers — match Color.scoreColor(for:) thresholds
    static let scoreExcellent = UIColor(hex: "#2D6A4F")   // 0.8–1.0  safeGreen
    static let scoreGood      = UIColor(hex: "#5EBF8A")   // 0.6–0.8  lightGreen
    static let scoreModerate  = UIColor(hex: "#D9A441")   // 0.4–0.6  brightAmber
    static let scoreFair      = UIColor(hex: "#F97316")   // 0.25–0.4 warningAmber (orange)
    static let scorePoor      = UIColor(hex: "#EF4444")   // <0.25    dangerRed

    // Traffic overlay
    static let trafficGreen  = UIColor(hex: "#2D6A4F")
    static let trafficAmber  = UIColor(hex: "#D97706")
    static let trafficRed    = UIColor(hex: "#DC2626")

    // Shade ribbon (comfort overlay on route polyline)
    static let shadeHigh     = UIColor(hex: "#123D2B")   // ≥ 0.7 — deep shaded
    static let shadeMid      = UIColor(hex: "#2D6A4F")   // 0.5–0.7
    static let shadeLow      = UIColor(hex: "#A8D5BA")   // 0.3–0.5
    static let shadeWarm     = UIColor(hex: "#D9A441")   // 0.1–0.3
    static let shadeExposed  = UIColor(hex: "#E76F51")   // < 0.1 — exposed

    /// UIColor equivalent of Color.scoreColor(for:).
    static func score(_ score: Float) -> UIColor {
        switch score {
        case 0.8...1.0: return .scoreExcellent
        case 0.6..<0.8: return .scoreGood
        case 0.4..<0.6: return .scoreModerate
        case 0.25..<0.4: return .scoreFair
        default:         return .scorePoor
        }
    }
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
    static let card: CGFloat = 18   // inline route/content cards
    static let lg:   CGFloat = 24
    static let xl:   CGFloat = 32
    static let pill: CGFloat = 999
}

// MARK: - Icon & button frame sizes
struct IconSize {
    static let button: CGFloat = 44   // minimum accessible tap target (HIG)
    static let lg:     CGFloat = 36   // large icon / label frame
    static let md:     CGFloat = 28   // medium icon
    static let sm:     CGFloat = 20   // small icon
    static let xs:     CGFloat = 18   // extra-small icon (inline with text)
}

// MARK: - Unit constants
enum Units {
    static let metersPerMile: Double = 1609.344
}
