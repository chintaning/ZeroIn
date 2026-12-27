import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct WeeklyShippedSummary {
    let weekStart: Date
    let weekEnd: Date
    let totalDuration: TimeInterval
    let shippedTasks: [TaskItem]
    let projectBreakdown: [(name: String, iconName: String, duration: TimeInterval, shippedCount: Int)]

    static func build(
        weekAnchor: Date,
        tasks: [TaskItem],
        sessions: [TimeSession],
        calendar: Calendar = .current
    ) -> WeeklyShippedSummary {
        let interval = calendar.dateInterval(of: .weekOfYear, for: weekAnchor)
            ?? DateInterval(start: calendar.startOfDay(for: weekAnchor), duration: 7 * 86400)
        let weekStart = interval.start
        let weekEnd = interval.end

        let weekSessions = sessions.filter { $0.startTime >= weekStart && $0.startTime < weekEnd }
        let totalDuration = weekSessions.reduce(0) { $0 + $1.elapsedDuration(at: .now) }

        let shippedTasks = tasks
            .filter { task in
                guard task.isCompleted, let completedAt = task.completedAt else { return false }
                return completedAt >= weekStart && completedAt < weekEnd
            }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }

        var byProject: [String: (name: String, iconName: String, duration: TimeInterval, shippedCount: Int)] = [:]
        for session in weekSessions {
            let key = session.task?.project?.id.uuidString ?? "unassigned"
            let name = session.task?.project?.name ?? "Unassigned"
            let icon = session.task?.project?.iconName ?? "tray"
            var entry = byProject[key] ?? (name: name, iconName: icon, duration: 0, shippedCount: 0)
            entry.duration += session.elapsedDuration(at: .now)
            byProject[key] = entry
        }
        for task in shippedTasks {
            let key = task.project?.id.uuidString ?? "unassigned"
            let name = task.project?.name ?? "Unassigned"
            let icon = task.project?.iconName ?? "tray"
            var entry = byProject[key] ?? (name: name, iconName: icon, duration: 0, shippedCount: 0)
            entry.shippedCount += 1
            byProject[key] = entry
        }

        let breakdown = byProject.values.sorted {
            if $0.duration != $1.duration { return $0.duration > $1.duration }
            return $0.shippedCount > $1.shippedCount
        }

        return WeeklyShippedSummary(
            weekStart: weekStart,
            weekEnd: weekEnd,
            totalDuration: totalDuration,
            shippedTasks: shippedTasks,
            projectBreakdown: breakdown
        )
    }

    func markdownDigest() -> String {
        let endDisplay = Calendar.current.date(byAdding: .day, value: -1, to: weekEnd) ?? weekEnd
        let rangeText = "\(weekStart.formatted(.dateTime.month(.abbreviated).day())) – \(endDisplay.formatted(.dateTime.month(.abbreviated).day()))"
        var lines: [String] = [
            "# ZeroIn Weekly Shipped (\(rangeText))",
            "- **Focus Time**: \(TimeFormatting.formatCompact(totalDuration))",
            "- **Tasks Shipped**: \(shippedTasks.count)",
            ""
        ]
        if !projectBreakdown.isEmpty {
            lines.append("## By Project")
            for item in projectBreakdown {
                lines.append("- **\(item.name)**: \(TimeFormatting.formatCompact(item.duration)) · \(item.shippedCount) shipped")
            }
            lines.append("")
        }
        if !shippedTasks.isEmpty {
            lines.append("## Shipped Highlights")
            for task in shippedTasks.prefix(12) {
                let proj = task.project.map { " (\($0.name))" } ?? ""
                lines.append("- [x] \(task.title)\(proj)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct WeeklyShippedSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\TaskItem.completedAt, order: .reverse)])
    private var allTasks: [TaskItem]

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    @State private var weekAnchor: Date = .now
    @State private var didCopyMarkdown = false
    @State private var isGeneratingStandup = false

    private var summary: WeeklyShippedSummary {
        WeeklyShippedSummary.build(weekAnchor: weekAnchor, tasks: allTasks, sessions: allSessions)
    }

    private var weekRangeLabel: String {
        let endDisplay = Calendar.current.date(byAdding: .day, value: -1, to: summary.weekEnd) ?? summary.weekEnd
        return "\(summary.weekStart.formatted(.dateTime.month(.abbreviated).day())) – \(endDisplay.formatted(.dateTime.month(.abbreviated).day()))"
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                HStack(spacing: 0) {
                    Button {
                        weekAnchor = Calendar.current.date(byAdding: .weekOfYear, value: -1, to: weekAnchor) ?? weekAnchor
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(ZeroInUI.hairlineBorder).frame(width: 1, height: 14)

                    Button {
                        weekAnchor = .now
                    } label: {
                        Text(weekRangeLabel)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(ZeroInUI.hairlineBorder).frame(width: 1, height: 14)

                    Button {
                        weekAnchor = Calendar.current.date(byAdding: .weekOfYear, value: 1, to: weekAnchor) ?? weekAnchor
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            ScrollView {
                shippedCard
            }

            HStack(spacing: 10) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary.markdownDigest(), forType: .string)
                    didCopyMarkdown = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        didCopyMarkdown = false
                    }
                } label: {
                    Label(didCopyMarkdown ? "Copied Markdown" : "Copy Markdown", systemImage: didCopyMarkdown ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                if IntelligenceService.shared.isEnabled {
                    Button {
                        guard !isGeneratingStandup else { return }
                        isGeneratingStandup = true
                        Task { @MainActor in
                            let report = await IntelligenceService.shared.generateWeeklyShippedReport(summary: summary)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(report, forType: .string)
                            isGeneratingStandup = false
                            didCopyMarkdown = true
                            try? await Task.sleep(for: .seconds(2))
                            didCopyMarkdown = false
                        }
                    } label: {
                        Label(isGeneratingStandup ? "Generating..." : "AI Standup", systemImage: isGeneratingStandup ? "hourglass" : "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(isGeneratingStandup)
                }

                Spacer()

                Button {
                    exportPNG()
                } label: {
                    Label("Save PNG...", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 500, height: 560)
        .background(ZeroInUI.canvasBackground(for: colorScheme))
    }

    private var shippedCard: some View {
        let accent = themeManager.accentFill(for: colorScheme)
        let accentFg = themeManager.accentForeground(for: colorScheme)
        let maxDuration = max(summary.projectBreakdown.first?.duration ?? 1, 1)

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WEEKLY SHIPPED")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                    Text(weekRangeLabel)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                }
                Spacer()
                Text("ZeroIn")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Focus Time")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(accentFg.opacity(0.75))
                    Text(TimeFormatting.formatCompact(summary.totalDuration))
                        .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentFg)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Shipped")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(summary.shippedTasks.count) tasks")
                        .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
            }

            if !summary.projectBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("BY PROJECT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)

                    ForEach(summary.projectBreakdown, id: \.name) { item in
                        let ratio = min(1, max(0.05, item.duration / maxDuration))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: item.iconName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(item.name)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(item.shippedCount) shipped · \(TimeFormatting.formatCompact(item.duration))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 5)
                                .overlay(alignment: .leading) {
                                    GeometryReader { geo in
                                        Capsule()
                                            .fill(Color.primary.opacity(0.78))
                                            .frame(width: max(5, geo.size.width * ratio))
                                    }
                                }
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            if !summary.shippedTasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("HIGHLIGHTS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)

                    ForEach(summary.shippedTasks.prefix(8)) { task in
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.8))
                            Text(task.title)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            if let proj = task.project?.name {
                                Text(proj)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private func exportPNG() {
        let renderer = ImageRenderer(
            content: shippedCard
                .padding(16)
                .background(ZeroInUI.canvasBackground(for: colorScheme))
                .environment(themeManager)
                .preferredColorScheme(colorScheme)
        )
        renderer.scale = 2.0

        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ZeroIn-Weekly-Shipped.png"
        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url)
        }
    }
}
