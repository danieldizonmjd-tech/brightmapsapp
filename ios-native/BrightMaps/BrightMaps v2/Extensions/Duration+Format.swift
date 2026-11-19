import Foundation

extension Int {
    /// Formats a duration in minutes as "X min" (< 60) or "X hr Y min" (≥ 60).
    var formattedDuration: String {
        if self < 60 { return "\(self) min" }
        let h = self / 60
        let m = self % 60
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }
}
