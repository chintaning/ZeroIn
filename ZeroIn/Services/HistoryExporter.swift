import Foundation

enum HistoryExporter {
    static func exportCSV(sessions: [TimeSession], referenceDate: Date = .now) -> String {
        var rows: [String] = ["Date,Start,End,DurationSeconds,DurationFormatted,Project,Task,Status"]
        let isoFormatter = ISO8601DateFormatter()
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"

        for session in sessions {
            let task = session.task
            let dateStr = dateFormatter.string(from: session.startTime)
            let startStr = isoFormatter.string(from: session.startTime)
            let endStr = session.endTime.map { isoFormatter.string(from: $0) } ?? "Running"
            let duration = session.elapsedDuration(at: session.isRunning ? referenceDate : .now)
            let formatted = TimeFormatting.formatClock(duration)
            let project = csvEscape(task?.project?.name ?? "Unassigned")
            let title = csvEscape(task?.title ?? "Deleted Task")
            let status = task?.status.title ?? "Unknown"

            rows.append("\(dateStr),\(startStr),\(endStr),\(Int(duration)),\(formatted),\(project),\(title),\(status)")
        }

        return rows.joined(separator: "\n")
    }

    static func exportMarkdown(
        sessions: [TimeSession],
        projectSummaries: [(id: String, name: String, colorHex: String, duration: TimeInterval)],
        rangeTitle: String,
        referenceDate: Date = .now
    ) -> String {
        var lines: [String] = []
        let total = sessions.reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? referenceDate : .now) }

        lines.append("# ZeroIn Time Report — \(rangeTitle)")
        lines.append("")
        lines.append("- **Total Time:** \(TimeFormatting.formatClock(total)) (\(TimeFormatting.formatCompact(total)))")
        lines.append("- **Sessions:** \(sessions.count)")
        lines.append("")

        if !projectSummaries.isEmpty {
            lines.append("## By Project")
            for item in projectSummaries {
                lines.append("- **\(item.name):** \(TimeFormatting.formatCompact(item.duration))")
            }
            lines.append("")
        }

        lines.append("## Sessions")
        lines.append("| Date | Project | Task | Duration |")
        lines.append("| --- | --- | --- | --- |")

        let dayFormatter = DateFormatter()
        dayFormatter.dateStyle = .medium
        dayFormatter.timeStyle = .none

        for session in sessions {
            let day = dayFormatter.string(from: session.startTime)
            let project = session.task?.project?.name ?? "Unassigned"
            let title = (session.task?.title ?? "Deleted Task").replacingOccurrences(of: "|", with: "\\|")
            let dur = TimeFormatting.formatClock(session.elapsedDuration(at: session.isRunning ? referenceDate : .now))
            lines.append("| \(day) | \(project) | \(title) | \(dur) |")
        }

        return lines.joined(separator: "\n")
    }

    private static func csvEscape(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        if escaped.contains(",") || escaped.contains("\"") || escaped.contains("\n") {
            return "\"\(escaped)\""
        }
        return escaped
    }
}
