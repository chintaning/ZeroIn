import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum HistoryDateRange: String, CaseIterable, Identifiable {
    case today = "Today"
    case thisWeek = "This Week"
    case allTime = "All Time"
    case custom = "Custom"

    var id: String { rawValue }
}

enum HistoryProjectFilter: Hashable {
    case all
    case inbox
    case project(UUID)
}

enum HistoryViewMode: String, CaseIterable, Identifiable {
    case sessions = "Sessions Log"
    case tasks = "Tasks Archive"
    case appActivity = "App Activity"

    var id: String { rawValue }
}

struct HistoryView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    @Query(sort: [SortDescriptor(\TaskItem.createdAt, order: .reverse)])
    private var allTasks: [TaskItem]

    @Query(sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)])
    private var projects: [Project]

    var showSidebarToggle: Bool = true
    var onToggleSidebar: () -> Void = {}

    @State private var viewMode: HistoryViewMode = .sessions
    @State private var searchText = ""
    @State private var projectFilter: HistoryProjectFilter = .all
    @State private var dateRange: HistoryDateRange = .thisWeek
    @State private var customStartDate: Date = Calendar.current.date(byAdding: .day, value: -7, to: .now) ?? .now
    @State private var customEndDate: Date = .now
    @State private var statusFilter: TaskStatusFilter = .all
    @State private var hoveredDay: Date?

    @State private var editingSession: TimeSession?
    @State private var sessionToDelete: TimeSession?
    @State private var isShowingWeeklyShipped = false

    private var dateInterval: (start: Date?, end: Date?) {
        let calendar = Calendar.current
        let now = Date()
        switch dateRange {
        case .today:
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start)
            return (start, end)
        case .thisWeek:
            let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            return (start, end)
        case .allTime:
            return (nil, nil)
        case .custom:
            let start = calendar.startOfDay(for: min(customStartDate, customEndDate))
            let endDay = calendar.startOfDay(for: max(customStartDate, customEndDate))
            let end = calendar.date(byAdding: .day, value: 1, to: endDay)
            return (start, end)
        }
    }

    private var filteredSessions: [TimeSession] {
        let interval = dateInterval
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return allSessions.filter { session in
            guard let task = session.task else { return false }

            if !matchesProjectFilter(task.project) { return false }
            if !matchesStatusFilter(task) { return false }

            if let start = interval.start, session.startTime < start { return false }
            if let end = interval.end, session.startTime >= end { return false }

            if !query.isEmpty {
                let matchesTitle = task.title.localizedCaseInsensitiveContains(query)
                let matchesNotes = task.notes.localizedCaseInsensitiveContains(query)
                let matchesProject = task.project?.name.localizedCaseInsensitiveContains(query) ?? false
                if !matchesTitle && !matchesNotes && !matchesProject { return false }
            }

            return true
        }
    }

    private var filteredTasks: [TaskItem] {
        let interval = dateInterval
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return allTasks.filter { task in
            if !matchesProjectFilter(task.project) { return false }
            if !matchesStatusFilter(task) { return false }

            if let start = interval.start, let end = interval.end {
                let referenceDate = task.archivedAt ?? task.completedAt ?? task.createdAt
                let hasSessionInRange = task.sessions.contains { $0.startTime >= start && $0.startTime < end }
                let taskInRange = referenceDate >= start && referenceDate < end
                if !hasSessionInRange && !taskInRange { return false }
            }

            if !query.isEmpty {
                let matchesTitle = task.title.localizedCaseInsensitiveContains(query)
                let matchesNotes = task.notes.localizedCaseInsensitiveContains(query)
                let matchesProject = task.project?.name.localizedCaseInsensitiveContains(query) ?? false
                if !matchesTitle && !matchesNotes && !matchesProject { return false }
            }

            return true
        }
    }

    private var totalFilteredDuration: TimeInterval {
        let now = timerEngine.currentTime
        return filteredSessions.reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
    }

    private var projectSummaries: [(id: String, name: String, colorHex: String, duration: TimeInterval)] {
        let now = timerEngine.currentTime
        var totals: [String: (name: String, colorHex: String, duration: TimeInterval)] = [:]

        for session in filteredSessions {
            let project = session.task?.project
            let key = project?.id.uuidString ?? "inbox"
            let name = project?.name ?? "Inbox"
            let hex = project?.colorHex ?? "#64748B"
            let dur = session.elapsedDuration(at: session.isRunning ? now : .now)

            if let existing = totals[key] {
                totals[key] = (existing.name, existing.colorHex, existing.duration + dur)
            } else {
                totals[key] = (name, hex, dur)
            }
        }

        return totals
            .map { (id: $0.key, name: $0.value.name, colorHex: $0.value.colorHex, duration: $0.value.duration) }
            .sorted { $0.duration > $1.duration }
    }

    private var sessionsGroupedByDay: [(day: Date, totalDuration: TimeInterval, sessions: [TimeSession])] {
        let calendar = Calendar.current
        let now = timerEngine.currentTime
        let grouped = Dictionary(grouping: filteredSessions) { session in
            calendar.startOfDay(for: session.startTime)
        }

        return grouped
            .map { day, sessions in
                let sorted = sessions.sorted { $0.startTime > $1.startTime }
                let total = sorted.reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
                return (day: day, totalDuration: total, sessions: sorted)
            }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(spacing: 0) {
            customTopBar
            if viewMode != .appActivity {
                filterHeader
                Divider()
                    .opacity(0.45)
                summaryCards
                Divider()
                    .opacity(0.45)
            } else {
                HStack(spacing: 10) {
                    viewModeSwitcher
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
                    .opacity(0.45)
            }

            if viewMode == .sessions {
                sessionsListView
            } else if viewMode == .tasks {
                tasksArchiveView
            } else {
                AppActivityView(searchText: searchText)
            }
        }
        .sheet(item: $editingSession) { session in
            SessionEditorSheet(session: session)
        }
        .sheet(isPresented: $isShowingWeeklyShipped) {
            WeeklyShippedSheetView()
        }
        .confirmationDialog(
            "Delete Time Session?",
            isPresented: Binding(
                get: { sessionToDelete != nil },
                set: { if !$0 { sessionToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let sessionToDelete {
                    timerEngine.deleteSession(sessionToDelete)
                    self.sessionToDelete = nil
                }
            }
            Button("Cancel", role: .cancel) {
                sessionToDelete = nil
            }
        } message: {
            Text("This will permanently remove this logged interval from the task's total time.")
        }
    }

    private var customTopBar: some View {
        HStack(spacing: 12) {
            if showSidebarToggle {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(Circle().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Toggle Sidebar")
            }

            Text("History & Time Log")
                .font(.system(.title2, design: .rounded).weight(.bold))

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Search tasks, notes, or projects...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .frame(width: 210)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

            Button {
                isShowingWeeklyShipped = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Weekly Shipped")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("View & export Weekly Shipped summary")

            Menu {
                Button {
                    exportReport(asCSV: true)
                } label: {
                    Label("Export CSV...", systemImage: "tablecells")
                }

                Button {
                    exportReport(asCSV: false)
                } label: {
                    Label("Export Markdown...", systemImage: "doc.plaintext")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .bold))
                    Text("Export")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .opacity(0.85)
                }
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(
                    Capsule()
                        .fill(themeManager.accentFill(for: colorScheme))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                )
                .shadow(color: themeManager.accentColor.opacity(0.28), radius: 6, y: 2)
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Export time log as CSV or Markdown")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var viewModeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(HistoryViewMode.allCases) { mode in
                let isSelected = viewMode == mode
                let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
                let selectedFG: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

                Button {
                    withAnimation(.snappy(duration: 0.16)) {
                        viewMode = mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? selectedFG : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(isSelected ? pillFill : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private var filterHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                viewModeSwitcher

                Menu {
                    Button {
                        projectFilter = .all
                    } label: {
                        Label("All Projects", systemImage: projectFilter == .all ? "checkmark" : "")
                    }
                    Button {
                        projectFilter = .inbox
                    } label: {
                        Label("Unassigned", systemImage: projectFilter == .inbox ? "checkmark" : "")
                    }
                    if !projects.isEmpty {
                        Divider()
                        ForEach(projects) { project in
                            Button {
                                projectFilter = .project(project.id)
                            } label: {
                                Label(project.name, systemImage: projectFilter == .project(project.id) ? "checkmark" : "")
                            }
                        }
                    }
                } label: {
                    menuPillLabel(selectedProjectFilterTitle)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                Menu {
                    ForEach(HistoryDateRange.allCases) { range in
                        Button {
                            dateRange = range
                        } label: {
                            Label(range.rawValue, systemImage: dateRange == range ? "checkmark" : "")
                        }
                    }
                } label: {
                    menuPillLabel(dateRange.rawValue)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                Menu {
                    ForEach(TaskStatusFilter.allCases) { status in
                        Button {
                            statusFilter = status
                        } label: {
                            Label(status.rawValue, systemImage: statusFilter == status ? "checkmark" : "")
                        }
                    }
                } label: {
                    menuPillLabel(statusFilter.rawValue)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                Spacer()
            }

            if dateRange == .custom {
                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Text("From")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        StyledDatePickerPill(selection: $customStartDate)
                    }
                    HStack(spacing: 6) {
                        Text("To")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        StyledDatePickerPill(selection: $customEndDate)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectedProjectFilterTitle: String {
        switch projectFilter {
        case .all: return "All Projects"
        case .inbox: return "Unassigned"
        case .project(let id):
            return projects.first(where: { $0.id == id })?.name ?? "Project"
        }
    }

    private func menuPillLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        .contentShape(Capsule())
    }

    private var last14DaysActivity: [(day: Date, duration: TimeInterval)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let now = timerEngine.currentTime

        var totalsByDay: [Date: TimeInterval] = [:]
        for session in filteredSessions {
            let day = calendar.startOfDay(for: session.startTime)
            totalsByDay[day, default: 0] += session.elapsedDuration(at: session.isRunning ? now : .now)
        }

        return (0..<14).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (day: day, duration: totalsByDay[day] ?? 0)
        }
    }

    private var summaryCards: some View {
        let completedTasksCount = filteredTasks.filter(\.isCompleted).count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // Hero Monochrome Time Card
                let accent = themeManager.accentFill(for: colorScheme)
                let accentFg = themeManager.accentForeground(for: colorScheme)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Total Time Logged")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(accentFg.opacity(0.75))
                    Text(TimeFormatting.formatClock(totalFilteredDuration))
                        .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentFg)
                    Text("\(dateRange.rawValue) · \(filteredSessions.count) session\(filteredSessions.count == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(accentFg.opacity(0.72))
                }
                .padding(14)
                .frame(minWidth: 230, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                        .fill(accent)
                )

                // Tasks Bento Card
                statCard(
                    title: "Tasks Completed",
                    value: String(format: "%02d", completedTasksCount),
                    subtitle: "of \(String(format: "%02d", filteredTasks.count)) tasks",
                    icon: "checkmark.circle.fill",
                    tint: .primary
                )

                // Daily Focus Activity Bar Chart Bento Card
                activityBarChartCard
            }
            .fixedSize(horizontal: false, vertical: true)

            if !projectSummaries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if totalFilteredDuration > 0 {
                        GeometryReader { geo in
                            let spacing: CGFloat = 3
                            let availableWidth = max(0, geo.size.width - CGFloat(max(0, projectSummaries.count - 1)) * spacing)
                            HStack(spacing: spacing) {
                                ForEach(Array(projectSummaries.enumerated()), id: \.element.id) { idx, item in
                                    let fraction = max(0.04, item.duration / totalFilteredDuration)
                                    let segmentWidth = max(24, availableWidth * fraction)
                                    let shade = max(0.18, 0.92 - Double(idx) * 0.18)
                                    let isHighContrastFill = shade >= 0.55
                                    let labelColor: Color = isHighContrastFill
                                        ? themeManager.accentForeground(for: colorScheme)
                                        : .primary

                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.primary.opacity(shade))

                                        if segmentWidth >= 72 {
                                            HStack(spacing: 4) {
                                                Text(item.name)
                                                    .font(.caption2.weight(.semibold))
                                                    .lineLimit(1)
                                                if segmentWidth >= 115 {
                                                    Text("· \(TimeFormatting.formatCompact(item.duration))")
                                                        .font(.caption2.monospacedDigit())
                                                        .opacity(0.8)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .foregroundStyle(labelColor)
                                            .padding(.horizontal, 8)
                                        }
                                    }
                                    .frame(width: segmentWidth, height: 28)
                                    .help("\(item.name): \(TimeFormatting.formatCompact(item.duration))")
                                }
                            }
                        }
                        .frame(height: 28)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(projectSummaries.enumerated()), id: \.element.id) { idx, item in
                                let shade = max(0.25, 0.9 - Double(idx) * 0.16)
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color.primary.opacity(shade))
                                        .frame(width: 8, height: 8)
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                    Text(TimeFormatting.formatCompact(item.duration))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(ZeroInUI.cardSurface(for: colorScheme))
                                )
                                .overlay(
                                    Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                                )
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var activityBarChartCard: some View {
        let days = last14DaysActivity
        let maxDuration = max(days.map(\.duration).max() ?? 0, 60)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Focus Activity (14d)", systemImage: "chart.bar.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let hoveredDay,
                   let match = days.first(where: { $0.day == hoveredDay }) {
                    Text("\(match.day.formatted(.dateTime.month(.abbreviated).day())) · \(TimeFormatting.formatCompact(match.duration))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(colorScheme == .dark ? Color(hex: "#111827") : .white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(colorScheme == .dark ? .white : Color(hex: "#111827")))
                }
            }

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days, id: \.day) { item in
                    let isHovered = hoveredDay == item.day
                    let ratio = item.duration / maxDuration
                    let barHeight = item.duration > 0 ? max(8, CGFloat(ratio) * 44) : 4

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(
                            item.duration > 0
                                ? (isHovered ? themeManager.accentColor : themeManager.accentColor.opacity(0.45))
                                : Color.primary.opacity(0.08)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: barHeight)
                        .onHover { hovering in
                            hoveredDay = hovering ? item.day : (hoveredDay == item.day ? nil : hoveredDay)
                        }
                }
            }
            .frame(height: 46, alignment: .bottom)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private func statCard(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 195, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var sessionsListView: some View {
        if sessionsGroupedByDay.isEmpty {
            ContentUnavailableView {
                Label("No time sessions found", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("Start a timer on any task or adjust your filters above.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(sessionsGroupedByDay, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(group.day.formatted(date: .complete, time: .omitted))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(TimeFormatting.formatClock(group.totalDuration))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)

                            VStack(spacing: 8) {
                                ForEach(group.sessions) { session in
                                    sessionRow(session)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                                .fill(ZeroInUI.cardSurface(for: colorScheme))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                                        )
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: TimeSession) -> some View {
        let task = session.task
        let duration = session.elapsedDuration(at: session.isRunning ? timerEngine.currentTime : .now)

        HStack(spacing: 12) {
            Circle()
                .fill(Color.primary.opacity(0.65))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(task?.title ?? "Deleted Task")
                        .font(.body.weight(.medium))
                    if task?.isCompleted == true {
                        Text("Completed")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Text(task?.project?.name ?? "Inbox")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("•")
                        .foregroundStyle(.tertiary)

                    if let endTime = session.endTime {
                        Text("\(session.startTime.formatted(date: .omitted, time: .shortened)) – \(endTime.formatted(date: .omitted, time: .shortened))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Started \(session.startTime.formatted(date: .omitted, time: .shortened)) (Running)")
                            .font(.caption)
                            .foregroundStyle(Color.primary)
                    }
                }
            }

            Spacer()

            Text(TimeFormatting.formatClock(duration))
                .font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(session.isRunning ? Color.primary : .primary)

            if !session.isRunning {
                Button {
                    editingSession = session
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help("Edit session interval")

                Button {
                    sessionToDelete = session
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Delete session")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var tasksArchiveView: some View {
        if filteredTasks.isEmpty {
            ContentUnavailableView {
                Label("No matching tasks", systemImage: "archivebox")
            } description: {
                Text("Try changing the project, date range, or status filters.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredTasks) { task in
                        HStack(spacing: 12) {
                            Button {
                                timerEngine.toggleCompletion(for: task)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(task.isCompleted ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(task.title)
                                    .font(.system(.callout, design: .rounded).weight(.semibold))
                                    .strikethrough(task.isCompleted)
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)

                                HStack(spacing: 8) {
                                    if let project = task.project {
                                        ProjectBadge(project: project)
                                    } else {
                                        Text("Unassigned")
                                    }

                                    Text("•")
                                    Text("\(task.sessions.count) session\(task.sessions.count == 1 ? "" : "s")")

                                    if let completedAt = task.completedAt {
                                        Text("•")
                                        Text("Done \(completedAt.formatted(date: .abbreviated, time: .shortened))")
                                    }

                                    if task.isArchived {
                                        Text("•")
                                        Label("Archived", systemImage: "archivebox.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if task.isArchived {
                                Button {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        timerEngine.restoreFromArchive(task)
                                    }
                                } label: {
                                    Label("Move to Main", systemImage: "arrow.uturn.backward")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(themeManager.accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(themeManager.accentColor.opacity(0.14))
                                        )
                                }
                                .buttonStyle(.plain)
                                .help("Move task back to the main view")
                            }

                            let isRunning = timerEngine.isRunning(task)
                            let duration = task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
                            Text(TimeFormatting.formatClock(duration))
                                .font(.callout.monospacedDigit().weight(.medium))
                                .foregroundStyle(isRunning ? themeManager.accentColor : .secondary)

                            Button {
                                timerEngine.toggle(task: task)
                            } label: {
                                Image(systemName: isRunning ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(isRunning ? themeManager.accentForeground(for: colorScheme) : .secondary)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        Circle()
                                            .fill(isRunning ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.07))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                .fill(ZeroInUI.cardSurface(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        )
                        .contextMenu {
                            if task.isArchived {
                                Button {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        timerEngine.restoreFromArchive(task)
                                    }
                                } label: {
                                    Label("Move to Main View", systemImage: "arrow.uturn.backward")
                                }
                            } else {
                                Button {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        timerEngine.archiveTask(task)
                                    }
                                } label: {
                                    Label("Move to Archive", systemImage: "archivebox")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
    }

    private func matchesProjectFilter(_ project: Project?) -> Bool {
        switch projectFilter {
        case .all:
            return true
        case .inbox:
            return project == nil
        case .project(let id):
            return project?.id == id
        }
    }

    private func matchesStatusFilter(_ task: TaskItem) -> Bool {
        switch statusFilter {
        case .active:
            return !task.isCompleted
        case .completed:
            return task.isCompleted
        case .all:
            return true
        }
    }

    private func exportReport(asCSV: Bool) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = asCSV ? [.commaSeparatedText] : [.plainText]
        panel.nameFieldStringValue = asCSV ? "ZeroIn-Sessions.csv" : "ZeroIn-Report.md"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let content: String
        if asCSV {
            content = HistoryExporter.exportCSV(sessions: filteredSessions, referenceDate: timerEngine.currentTime)
        } else {
            content = HistoryExporter.exportMarkdown(
                sessions: filteredSessions,
                projectSummaries: projectSummaries,
                rangeTitle: dateRange.rawValue,
                referenceDate: timerEngine.currentTime
            )
        }

        try? content.write(to: url, atomically: true, encoding: .utf8)
    }
}
