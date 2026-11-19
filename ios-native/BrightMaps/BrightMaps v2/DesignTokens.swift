import SwiftUI

extension Color {
    static let bmGreen      = Color.adaptive(light: "#123D2B", dark: "#5DCAA5")
    static let bmGreenLight = Color.adaptive(light: "#EAF3DE", dark: "#10281B")
    static let bmGreenMid   = Color(hex: "#5DCAA5")
    static let bmGreenDark  = Color(hex: "#0F4A26")
    static let bmBackground = Color.adaptive(light: "#F0F5F0", dark: "#06120C")
    static let bmCardBg     = Color.adaptive(light: "#FFFFFF", dark: "#07150E")
    static let bmText       = Color.adaptive(light: "#0D1F10", dark: "#F7FAF5")
    static let bmTextSecond = Color.adaptive(light: "#5A7A5A", dark: "#B7C8BB")
    static let bmBorder     = Color.adaptive(light: "#D8E8D8", dark: "#1B3325")
    static let bmDanger     = Color(hex: "#E24B4A")
    static let bmAmber      = Color(hex: "#F0C060")
}
