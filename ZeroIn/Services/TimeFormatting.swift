import Foundation

enum TimeFormatting {
    /// Formats elapsed seconds as `MM:SS` under 1 hour or `H:MM:SS` at or above 1 hour.
    static func formatClock(_ interval: TimeInterval) -> String {
        let totalSeconds = max(0, Int(interval.rounded(.down)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Formats duration concisely for task badges and project totals (e.g., `42m`, `1h 25m`, `35s`).
    static func formatCompact(_ interval: TimeInterval) -> String {
        let totalSeconds = max(0, Int(interval.rounded(.down)))
        if totalSeconds == 0 {
            return "0m"
        }
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// Formats the Menu Bar status item title: `▶ Task Title · 42:15`.
    static func formatMenuBarLabel(
        title: String,
        elapsed: TimeInterval,
        prefixSymbol: String = "▶",
        maxTitleLength: Int = 20
    ) -> String {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle: String
        if cleaned.isEmpty {
            displayTitle = "Untitled"
        } else if cleaned.count > maxTitleLength {
            displayTitle = String(cleaned.prefix(maxTitleLength - 1)) + "…"
        } else {
            displayTitle = cleaned
        }
        return "\(prefixSymbol) \(displayTitle) · \(formatClock(elapsed))"
    }
}
