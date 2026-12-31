import SwiftData
import SwiftUI

/// Displays automatic app-usage totals and session timeline for a selected day (default Today),
/// with delete-session, clear-day, exclude-app, and optional 1-click assign-to-task actions.
struct AppActivityView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(AutoTrackingService.self) private var autoTrackingService
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let searchText: String

    @Query(sort: [SortDescriptor(\AppUsageSession.startTime, order: .reverse)])
    private var allAppSessions: [AppUsageSession]

    @Query(
        filter: #Predicate<TaskItem> { !$0.isCompleted && !$0.isArchived },
        sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)]
    )
    private var activeTasks: [TaskItem]

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var showClearDayConfirmation = false

    private var calendar: Calendar { Calendar.current }

    private var daySessions: [AppUsageSession] {
        let start = calendar.startOfDay(for: selectedDay)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = autoTrackingService.currentTime
        return allAppSessions
            .filter { session in
                guard session.startTime >= start && session.startTime < end else { return false }
                let elapsed = session.elapsedDuration(at: session.isRunning ? now : .now)
                guard elapsed >= AutoTrackingService.minimumSessionDuration else { return false }
                if !query.isEmpty {
                    return session.appName.localizedCaseInsensitiveContains(query)
                }
                return true
            }
            .sorted { $0.startTime > $1.startTime }
    }

    private var totalDayDuration: TimeInterval {
        let now = autoTrackingService.currentTime
        return daySessions.reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
    }

    private var appTotals: [(bundleID: String, appName: String, duration: TimeInterval, sessionCount: Int)] {
        let now = autoTrackingService.currentTime
        let grouped = Dictionary(grouping: daySessions, by: \.bundleID)
        return grouped.map { bundleID, sessions in
            let name = sessions.first?.appName ?? bundleID
            let total = sessions.reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
            return (bundleID: bundleID, appName: name, duration: total, sessionCount: sessions.count)
        }
        .sorted { $0.duration > $1.duration }
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlsBar
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider().opacity(0.35)

            if daySessions.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                appSummaryCards
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                HStack(alignment: .top, spacing: 14) {
                    perAppTotalsPanel
                        .frame(width: 320)
                        .frame(maxHeight: .infinity)

                    timelinePanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(16)
                .padding(.bottom, timerEngine.activeTask != nil ? 64 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog(
            "Clear App Activity for \(selectedDay.formatted(.dateTime.month(.abbreviated).day()))?",
            isPresented: $showClearDayConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Day", role: .destructive) {
                autoTrackingService.deleteAllSessions(on: selectedDay, calendar: calendar)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently remove all auto-tracked app sessions for this day.")
        }
    }

    private var topControlsBar: some View {
        HStack(spacing: 10) {
            // Day navigation pill
            HStack(spacing: 0) {
                Button {
                    selectedDay = calendar.date(byAdding: .day, value: -1, to: selectedDay) ?? selectedDay
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle().fill(ZeroInUI.hairlineBorder).frame(width: 1, height: 14)

                Button {
                    selectedDay = calendar.startOfDay(for: .now)
                } label: {
                    Text(calendar.isDateInToday(selectedDay) ? "Today" : selectedDay.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle().fill(ZeroInUI.hairlineBorder).frame(width: 1, height: 14)

                Button {
                    selectedDay = calendar.date(byAdding: .day, value: 1, to: selectedDay) ?? selectedDay
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

            Spacer()

            // Quick Auto-Tracking status / toggle
            Button {
                if autoTrackingService.isEnabled {
                    autoTrackingService.togglePause()
                } else {
                    autoTrackingService.isEnabled = true
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(autoTrackingService.isActivelyRecording ? Color.primary : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(statusButtonLabel)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            if !daySessions.isEmpty {
                Button(role: .destructive) {
                    showClearDayConfirmation = true
                } label: {
                    Text("Clear Day")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red.opacity(0.85))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(0.08)))
                        .overlay(Capsule().strokeBorder(Color.red.opacity(0.20), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var appSummaryCards: some View {
        let accent = themeManager.accentFill(for: colorScheme)
        let accentFg = themeManager.accentForeground(for: colorScheme)
        let topAppName = appTotals.first?.appName ?? "—"
        let dayLabel = calendar.isDateInToday(selectedDay) ? "Today" : selectedDay.formatted(.dateTime.month(.abbreviated).day())

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("App Time Recorded")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accentFg.opacity(0.75))
                Text(TimeFormatting.formatClock(totalDayDuration))
                    .font(.system(size: 26, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(accentFg)
                Text("\(dayLabel) · Top: \(topAppName)")
                    .font(.caption2)
                    .foregroundStyle(accentFg.opacity(0.72))
                    .lineLimit(1)
            }
            .padding(14)
            .frame(minWidth: 230, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).fill(accent))

            summaryBentoCard(title: "Apps Used", value: String(format: "%02d", appTotals.count), subtitle: "distinct apps", icon: "macwindow")
            summaryBentoCard(title: "Sessions", value: String(format: "%02d", daySessions.count), subtitle: "recorded blocks", icon: "clock.arrow.circlepath")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func summaryBentoCard(title: String, value: String, subtitle: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 24, weight: .light, design: .rounded).monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private var statusButtonLabel: String {
        switch autoTrackingService.state {
        case .off: return "Enable Auto Tracking"
        case .paused: return "Auto Paused · Resume"
        case .idle: return "Auto Idle"
        case .tracking(let appName): return "Tracking: \(appName)"
        case .autoLoggingTask(let taskTitle): return "Auto-logging: \(taskTitle)"
        }
    }

    private var perAppTotalsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TIME BY APP")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            ScrollView {
                LazyVStack(spacing: 8) {
                    let maxDuration = max(appTotals.first?.duration ?? 1, 1)
                    ForEach(appTotals, id: \.bundleID) { item in
                        let ratio = min(1, max(0.04, item.duration / maxDuration))
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                AppIconThumbnail(bundleID: item.bundleID, size: 18)
                                Text(item.appName)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(TimeFormatting.formatCompact(item.duration))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.primary)
                            }

                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 5)
                                .overlay(alignment: .leading) {
                                    GeometryReader { geo in
                                        Capsule()
                                            .fill(Color.primary.opacity(0.75))
                                            .frame(width: max(5, geo.size.width * ratio))
                                    }
                                }
                                .clipShape(Capsule())

                            HStack {
                                Text("\(item.sessionCount) \(item.sessionCount == 1 ? "session" : "sessions")")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                if !autoTrackingService.isExcluded(bundleID: item.bundleID) {
                                    Button {
                                        autoTrackingService.excludeApp(bundleID: item.bundleID, appName: item.appName)
                                    } label: {
                                        Text("Exclude")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Stop tracking \(item.appName)")
                                }
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private var timelinePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SESSION TIMELINE")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(daySessions) { session in
                        let duration = session.elapsedDuration(at: session.isRunning ? autoTrackingService.currentTime : .now)
                        HStack(spacing: 10) {
                            AppIconThumbnail(bundleID: session.bundleID, size: 20)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.appName)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)

                                if let title = session.windowTitle, !title.isEmpty {
                                    Text(title)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }

                                HStack(spacing: 4) {
                                    Text(session.startTime.formatted(date: .omitted, time: .shortened))
                                    Text("→")
                                    Text(session.endTime?.formatted(date: .omitted, time: .shortened) ?? "Now")
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            Text(TimeFormatting.formatCompact(duration))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.primary)

                            if autoTrackingService.isAssignToTaskEnabled {
                                if session.isAssigned {
                                    Text("Assigned")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                } else if !activeTasks.isEmpty {
                                    Menu {
                                        ForEach(activeTasks) { task in
                                            Button {
                                                autoTrackingService.assignSession(session, to: task, timerEngine: timerEngine)
                                            } label: {
                                                if let project = task.project {
                                                    Text("\(task.title) (\(project.name))")
                                                } else {
                                                    Text(task.title)
                                                }
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "plus.circle")
                                                .font(.system(size: 10, weight: .semibold))
                                            Text("Assign")
                                                .font(.system(size: 10.5, weight: .semibold))
                                        }
                                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                                    }
                                    .menuStyle(.button)
                                    .buttonStyle(.plain)
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                }
                            }

                            Button(role: .destructive) {
                                autoTrackingService.deleteSession(session)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .help("Delete session")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "macwindow")
                .font(.title)
                .foregroundStyle(.tertiary)
            Text("No app activity recorded")
                .font(.headline)
            Text(autoTrackingService.isEnabled
                 ? "Switch between apps to record automatic sessions."
                 : "Auto tracking is off by default. Enable it above or in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

private struct AppIconThumbnail: View {
    let bundleID: String
    let size: CGFloat

    @MainActor
    private static var iconCache: [String: NSImage] = [:]

    private var appIcon: NSImage? {
        if let cached = Self.iconCache[bundleID] {
            return cached
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.iconCache[bundleID] = icon
        return icon
    }

    var body: some View {
        if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.72))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
