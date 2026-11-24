import Foundation

extension Int {
    /// Formats a duration stored in minutes.
    var formattedDuration: String {
        if self < 60 { return "\(self) min" }
        let hours = self / 60
        let minutes = self % 60
        return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
    }
}
