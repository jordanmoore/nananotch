import Foundation

/// Wording for durations and moments, kept short enough for a row.
enum TimeText {
    /// "42m", "3h 12m", "4d 2h".
    static func span(_ interval: TimeInterval) -> String {
        let minutes = max(Int((interval / 60).rounded(.up)), 0)
        if minutes < 60 { return "\(max(minutes, 1))m" }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
        }
        let days = hours / 24
        let rest = hours % 24
        return rest == 0 ? "\(days)d" : "\(days)d \(rest)h"
    }

    /// "just now", "5m ago", "3h ago", "2d ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h ago" }
        return "\(Int(seconds / 86400))d ago"
    }

    /// The clock in at most five characters, for the space beside the notch:
    /// seconds for the first ten minutes, then "12m", then "1h 5m".
    static func compactClock(_ interval: TimeInterval) -> String {
        let total = max(Int(interval), 0)
        if total < 600 { return clock(interval) }
        if total < 3600 { return "\(total / 60)m" }
        let (hours, minutes) = (total / 3600, (total % 3600) / 60)
        return hours < 10 ? "\(hours)h \(minutes)m" : "\(hours)h"
    }

    /// A running clock for a turn in progress: "0:07", "12:40", "1:02:15".
    static func clock(_ interval: TimeInterval) -> String {
        let total = max(Int(interval), 0)
        let (hours, minutes, seconds) = (total / 3600, (total % 3600) / 60, total % 60)
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
