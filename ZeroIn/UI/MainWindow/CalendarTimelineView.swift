import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum CalendarDisplayMode: String, CaseIterable, Identifiable {
    case day = "Day"
    case week = "Week"
    case month = "Month"

    var id: String { rawValue }
}

struct TimelineSessionBlock: Identifiable {
    let id: String
    let session: TimeSession
    let task: TaskItem
    let clippedStart: Date
    let clippedEnd: Date
    let startMinuteOfDay: Double
    let durationMinutes: Double
    let isRunning: Bool
}

enum TimelineLayoutHelper {
    static func clippedBlocks(
        from sessions: [TimeSession],
        on day: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [TimelineSessionBlock] {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return []
        }

        var blocks: [TimelineSessionBlock] = []
        for session in sessions {
            guard let task = session.task else { continue }
            let rawStart = session.startTime
            let rawEnd = session.isRunning ? max(rawStart, now) : (session.endTime ?? rawStart)
            guard rawEnd > dayStart, rawStart < dayEnd else { continue }

            let clippedStart = max(rawStart, dayStart)
            let clippedEnd = min(rawEnd, dayEnd)
            let startMinutes = clippedStart.timeIntervalSince(dayStart) / 60.0
            let durationMinutes = max(0, clippedEnd.timeIntervalSince(clippedStart) / 60.0)

            blocks.append(
                TimelineSessionBlock(
                    id: "\(session.id.uuidString)-\(Int(dayStart.timeIntervalSince1970))",
                    session: session,
                    task: task,
                    clippedStart: clippedStart,
                    clippedEnd: clippedEnd,
                    startMinuteOfDay: startMinutes,
                    durationMinutes: durationMinutes,
                    isRunning: session.isRunning && rawEnd >= dayStart && rawStart < dayEnd
                )
            )
        }

        return blocks.sorted { lhs, rhs in
            if lhs.startMinuteOfDay != rhs.startMinuteOfDay {
                return lhs.startMinuteOfDay < rhs.startMinuteOfDay
            }
            return lhs.durationMinutes > rhs.durationMinutes
        }
    }

    static func weekDays(containing anchorDate: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start
            ?? calendar.startOfDay(for: anchorDate)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    static func snappedMinuteOfDay(forY y: CGFloat, hourHeight: CGFloat, step: Int = 15) -> Int {
        let rawMinutes = Double(y / hourHeight) * 60.0
        let clamped = max(0, min(24 * 60, rawMinutes))
        let snapped = Int((clamped / Double(step)).rounded()) * step
        return max(0, min(24 * 60, snapped))
    }
}

private struct ManualLogSlot: Identifiable {
    let id = UUID()
    let day: Date
    let startTime: Date
    let endTime: Date
}

struct CalendarTimelineView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .forward)])
    private var allSessions: [TimeSession]

    @Query(sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)])
    private var allTasks: [TaskItem]

    @Binding var selectedTask: TaskItem?

    @State private var mode: CalendarDisplayMode = .week
    @State private var anchorDate: Date = Calendar.current.startOfDay(for: .now)
    @State private var hasScrolledToInitialHour = false
    @State private var dragDay: Date?
    @State private var dragStartMinute: Int?
    @State private var dragEndMinute: Int?
    @State private var pendingManualLogSlot: ManualLogSlot?
    @State private var resizingSessionID: UUID?
    @State private var resizingEndMinute: Int?
    @State private var autoPlanFeedback: String?
    @Namespace private var calendarModeNamespace
    private enum SidebarTaskScope: String, CaseIterable, Identifiable {
        case all = "All"
        case today = "Today"
        var id: String { rawValue }
    }

    @State private var showTaskSidebar = true
    @State private var sidebarSearch = ""
    @State private var sidebarScope: SidebarTaskScope = .all
    @State private var hoveredSidebarTaskID: UUID?
    @State private var hoveredWeekDay: Date?
    @State private var dropPreviewDay: Date?
    @State private var dropPreviewMinute: Int?

    private let hourHeight: CGFloat = 54
    private let timeAxisWidth: CGFloat = 52

    private var calendar: Calendar { Calendar.current }

    private var periodTitle: String {
        switch mode {
        case .day:
            return anchorDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year())
        case .week:
            let days = TimelineLayoutHelper.weekDays(containing: anchorDate, calendar: calendar)
            guard let first = days.first, let last = days.last else { return "" }
            return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        case .month:
            return anchorDate.formatted(.dateTime.month(.wide).year())
        }
    }

    private var periodTrackedDuration: TimeInterval {
        let now = timerEngine.currentTime
        switch mode {
        case .day:
            return dayTrackedDuration(for: anchorDate, now: now)
        case .week:
            return TimelineLayoutHelper.weekDays(containing: anchorDate, calendar: calendar)
                .reduce(0) { $0 + dayTrackedDuration(for: $1, now: now) }
        case .month:
            guard let interval = calendar.dateInterval(of: .month, for: anchorDate) else { return 0 }
            var total: TimeInterval = 0
            var cursor = interval.start
            while cursor < interval.end {
                total += dayTrackedDuration(for: cursor, now: now)
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return total
        }
    }

    private func dayTrackedDuration(for day: Date, now: Date) -> TimeInterval {
        TimelineLayoutHelper.clippedBlocks(from: allSessions, on: day, now: now, calendar: calendar)
            .reduce(0) { $0 + $1.clippedEnd.timeIntervalSince($1.clippedStart) }
    }

    private func dueTasks(on day: Date) -> [TaskItem] {
        allTasks.filter { task in
            guard !task.isArchived, !task.isCompleted, let due = task.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerControls
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

            Divider().opacity(0.45)

            Group {
                switch mode {
                case .day:
                    HStack(spacing: 0) {
                        if showTaskSidebar {
                            calendarTaskSidebar
                                .padding([.top, .bottom, .leading], 10)
                        }
                        dailyTimelineView
                    }
                    .transition(.opacity)
                case .week:
                    HStack(spacing: 0) {
                        if showTaskSidebar {
                            calendarTaskSidebar
                                .padding([.top, .bottom, .leading], 10)
                        }
                        weeklyTimelineView
                    }
                    .transition(.opacity)
                case .month:
                    monthlyCalendarView
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.2), value: mode)
            .animation(.snappy(duration: 0.2), value: showTaskSidebar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $pendingManualLogSlot) { slot in
            ManualTimelineLogSheet(
                slot: slot,
                tasks: allTasks.filter { !$0.isArchived && !$0.isCompleted }
            )
        }
    }

    // MARK: - Header Controls

    private var headerControls: some View {
        HStack(spacing: 12) {
            if mode != .month {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showTaskSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(showTaskSidebar ? themeManager.accentForeground(for: colorScheme) : .secondary)
                        .frame(width: 30, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(showTaskSidebar ? themeManager.accentFill(for: colorScheme) : ZeroInUI.cardSurface(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(showTaskSidebar ? "Hide Tasks Sidebar" : "Show Tasks Sidebar")
            }

            // Unified < | Today | > Segmented Navigation Pill
            HStack(spacing: 0) {
                Button {
                    shiftPeriod(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle()
                    .fill(ZeroInUI.hairlineBorder)
                    .frame(width: 1, height: 14)

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        anchorDate = calendar.startOfDay(for: .now)
                    }
                } label: {
                    Text("Today")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle()
                    .fill(ZeroInUI.hairlineBorder)
                    .frame(width: 1, height: 14)

                Button {
                    shiftPeriod(by: 1)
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

            Text(periodTitle)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .tracking(-0.2)

            if periodTrackedDuration > 0 {
                Text(TimeFormatting.formatCompact(periodTrackedDuration))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .contentTransition(.numericText())
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
            }

            Spacer()

            // 1-Click Auto-Plan Day
            Button {
                let targetDay: Date
                if mode == .day {
                    targetDay = anchorDate
                } else {
                    targetDay = calendar.isDate(anchorDate, equalTo: .now, toGranularity: .weekOfYear) ? .now : anchorDate
                }
                let count = timerEngine.autoPlanDay(targetDay: targetDay, calendar: calendar)
                withAnimation(.snappy(duration: 0.2)) {
                    autoPlanFeedback = count > 0 ? "Planned \(count)" : "Nothing to plan"
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2.5))
                    withAnimation(.easeOut(duration: 0.2)) {
                        autoPlanFeedback = nil
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text(autoPlanFeedback ?? "Auto-Plan")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(TactileButtonStyle())
            .help("Automatically schedule unscheduled Today & due tasks into open time slots")

            // Day / Week / Month switcher
            HStack(spacing: 2) {
                ForEach(CalendarDisplayMode.allCases) { item in
                    let isSelected = mode == item
                    let pillFill = themeManager.accentFill(for: colorScheme)
                    let selectedFG = themeManager.accentForeground(for: colorScheme)

                    Button {
                        withAnimation(ZeroInMotion.easeInCubic) {
                            mode = item
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? selectedFG : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(pillFill)
                                        .matchedGeometryEffect(id: "activeCalendarMode", in: calendarModeNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        }
    }

    private func shiftPeriod(by delta: Int) {
        let component: Calendar.Component
        switch mode {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        }
        if let updated = calendar.date(byAdding: component, value: delta, to: anchorDate) {
            withAnimation(.snappy(duration: 0.2)) {
                anchorDate = updated
            }
        }
    }

    // MARK: - Daily Timeline (Sessions Only)

    private var dailyTimelineView: some View {
        let blocks = TimelineLayoutHelper.clippedBlocks(
            from: allSessions,
            on: anchorDate,
            now: timerEngine.currentTime,
            calendar: calendar
        )
        let isToday = calendar.isDateInToday(anchorDate)

        return ScrollViewReader { proxy in
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    timeAxisColumn

                    ZStack(alignment: .topLeading) {
                        hourGridLines(columnCount: 1)

                        if isToday {
                            currentTimeIndicatorLine
                        }

                        if let dragDay, calendar.isDate(dragDay, inSameDayAs: anchorDate),
                           let sMin = dragStartMinute, let eMin = dragEndMinute {
                            dragPreviewBlock(startMinute: min(sMin, eMin), endMinute: max(sMin, eMin), isCompact: false)
                                .padding(.horizontal, 10)
                        }

                        if let dropDay = dropPreviewDay, calendar.isDate(dropDay, inSameDayAs: anchorDate),
                           let dropMin = dropPreviewMinute {
                            dragPreviewBlock(startMinute: dropMin, endMinute: min(24 * 60, dropMin + 30), isCompact: false)
                                .padding(.horizontal, 10)
                        }

                        ForEach(blocks) { block in
                            timelineBlockCard(block, isCompact: false, day: anchorDate)
                                .padding(.horizontal, 10)
                        }

                        if blocks.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "clock.badge.questionmark")
                                    .font(.title2)
                                    .foregroundStyle(.tertiary)
                                Text("No focus sessions logged on this day")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text("Press Play on any task, or drag on the timeline to log time.")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, hourHeight * 9)
                        }
                    }
                    .frame(height: hourHeight * 24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .gesture(dragToLogGesture(for: anchorDate))
                    .onDrop(of: [.utf8PlainText, .plainText], delegate: TimelineDropDelegate(
                        day: anchorDate,
                        hourHeight: hourHeight,
                        calendar: calendar,
                        onHoverMinute: { minute in
                            dropPreviewDay = anchorDate
                            dropPreviewMinute = minute
                        },
                        onExit: {
                            dropPreviewDay = nil
                            dropPreviewMinute = nil
                        },
                        onDropTaskID: { taskID, minute in
                            handleTaskDrop(taskID: taskID, on: anchorDate, startMinute: minute)
                        }
                    ))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .padding(.bottom, timerEngine.activeTask != nil ? 76 : 12)
            }
            .onAppear {
                scrollToTargetHour(proxy: proxy)
            }
        }
    }

    // MARK: - Weekly Calendar + Timeline

    private var weeklyTimelineView: some View {
        let days = TimelineLayoutHelper.weekDays(containing: anchorDate, calendar: calendar)
        let now = timerEngine.currentTime

        return VStack(spacing: 0) {
            // Sticky 7-Day Header
            HStack(spacing: 4) {
                Color.clear
                    .frame(width: timeAxisWidth, height: 1)

                ForEach(days, id: \.self) { day in
                    weekDayHeaderCell(day: day, now: now)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(ZeroInUI.canvasBackground(for: colorScheme).opacity(0.55))

            Divider().opacity(0.35)

            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        timeAxisColumn

                        HStack(alignment: .top, spacing: 0) {
                            ForEach(days, id: \.self) { day in
                                let blocks = TimelineLayoutHelper.clippedBlocks(
                                    from: allSessions,
                                    on: day,
                                    now: now,
                                    calendar: calendar
                                )
                                let isToday = calendar.isDateInToday(day)

                                ZStack(alignment: .topLeading) {
                                    if isToday {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.028))
                                    }

                                    hourGridLines(columnCount: 1)

                                    if isToday {
                                        currentTimeIndicatorLine
                                    }

                                    if let dragDay, calendar.isDate(dragDay, inSameDayAs: day),
                                       let sMin = dragStartMinute, let eMin = dragEndMinute {
                                        dragPreviewBlock(startMinute: min(sMin, eMin), endMinute: max(sMin, eMin), isCompact: true)
                                            .padding(.horizontal, 3)
                                    }

                                    if let dropDay = dropPreviewDay, calendar.isDate(dropDay, inSameDayAs: day),
                                       let dropMin = dropPreviewMinute {
                                        dragPreviewBlock(startMinute: dropMin, endMinute: min(24 * 60, dropMin + 30), isCompact: true)
                                            .padding(.horizontal, 3)
                                    }

                                    ForEach(blocks) { block in
                                        timelineBlockCard(block, isCompact: true, day: day)
                                            .padding(.horizontal, 3)
                                    }
                                }
                                .frame(height: hourHeight * 24)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .contentShape(Rectangle())
                                .gesture(dragToLogGesture(for: day))
                                .onDrop(of: [.utf8PlainText, .plainText], delegate: TimelineDropDelegate(
                                    day: day,
                                    hourHeight: hourHeight,
                                    calendar: calendar,
                                    onHoverMinute: { minute in
                                        dropPreviewDay = day
                                        dropPreviewMinute = minute
                                    },
                                    onExit: {
                                        if let dropPreviewDay, calendar.isDate(dropPreviewDay, inSameDayAs: day) {
                                            self.dropPreviewDay = nil
                                            self.dropPreviewMinute = nil
                                        }
                                    },
                                    onDropTaskID: { taskID, minute in
                                        handleTaskDrop(taskID: taskID, on: day, startMinute: minute)
                                    }
                                ))
                                .overlay(alignment: .leading) {
                                    Rectangle()
                                        .fill(ZeroInUI.hairlineBorder)
                                        .frame(width: 1)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .padding(.bottom, timerEngine.activeTask != nil ? 76 : 12)
                }
                .onAppear {
                    scrollToTargetHour(proxy: proxy)
                }
            }
        }
    }

    // MARK: - Monthly Calendar Overview

    private var monthlyCalendarView: some View {
        let gridDays = monthGridDates(for: anchorDate)
        let weekdaySymbols = orderedWeekdaySymbols()
        let now = timerEngine.currentTime

        return ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(weekdaySymbols, id: \.self) { symbol in
                        Text(symbol.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7),
                    spacing: 8
                ) {
                    ForEach(Array(gridDays.enumerated()), id: \.offset) { _, day in
                        if let day {
                            let isToday = calendar.isDateInToday(day)
                            let blocks = TimelineLayoutHelper.clippedBlocks(from: allSessions, on: day, now: now, calendar: calendar)
                            let total = blocks.reduce(0.0) { $0 + $1.clippedEnd.timeIntervalSince($1.clippedStart) }
                            let due = dueTasks(on: day)

                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    anchorDate = day
                                    mode = .day
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(day.formatted(.dateTime.day()))
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(isToday ? themeManager.accentForeground(for: colorScheme) : .primary)
                                            .padding(.horizontal, isToday ? 6 : 0)
                                            .padding(.vertical, isToday ? 2 : 0)
                                            .background(Capsule().fill(isToday ? themeManager.accentFill(for: colorScheme) : Color.clear))

                                        Spacer()

                                        if !due.isEmpty {
                                            Text("\(due.count) due")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.orange)
                                        }
                                    }

                                    Spacer(minLength: 0)

                                    if total > 0 {
                                        Text(TimeFormatting.formatCompact(total))
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(themeManager.accentColor)
                                    }

                                    if !blocks.isEmpty {
                                        HStack(spacing: 3) {
                                            ForEach(blocks.prefix(4)) { _ in
                                                Capsule()
                                                    .fill(themeManager.accentColor.opacity(0.65))
                                                    .frame(height: 4)
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isToday ? Color.primary.opacity(0.05) : ZeroInUI.bentoSurface(for: colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isToday ? themeManager.accentColor.opacity(0.75) : ZeroInUI.hairlineBorder, lineWidth: isToday ? 1.5 : 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Color.clear
                                .frame(minHeight: 82)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, timerEngine.activeTask != nil ? 90 : 24)
        }
    }

    // MARK: - Timeline Building Blocks

    private var timeAxisColumn: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(formatHourLabel(hour))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: timeAxisWidth, height: hourHeight, alignment: .topTrailing)
                    .padding(.trailing, 8)
                    .offset(y: -6)
                    .id("hour-\(hour)")
            }
        }
    }

    private func hourGridLines(columnCount: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(ZeroInUI.hairlineBorder)
                        .frame(height: 1)
                    Spacer()
                }
                .frame(height: hourHeight)
            }
        }
    }

    private var currentTimeIndicatorLine: some View {
        let now = timerEngine.currentTime
        let dayStart = calendar.startOfDay(for: now)
        let minutes = now.timeIntervalSince(dayStart) / 60.0
        let offsetY = CGFloat(minutes / 60.0) * hourHeight

        return HStack(spacing: 0) {
            Text(now.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))

            Rectangle()
                .fill(themeManager.accentColor)
                .frame(height: 1.5)
        }
        .offset(x: -2, y: offsetY - 8)
    }

    private func timelineBlockCard(_ block: TimelineSessionBlock, isCompact: Bool, day: Date) -> some View {
        let color = block.task.project.map { Color(hex: $0.colorHex) } ?? themeManager.accentColor
        let isResizing = resizingSessionID == block.session.id
        let effectiveEndMinute = isResizing ? Double(resizingEndMinute ?? Int(block.startMinuteOfDay + block.durationMinutes)) : (block.startMinuteOfDay + block.durationMinutes)
        let effectiveDurationMinutes = max(15, effectiveEndMinute - block.startMinuteOfDay)
        let topOffset = CGFloat(block.startMinuteOfDay / 60.0) * hourHeight
        let rawHeight = CGFloat(effectiveDurationMinutes / 60.0) * hourHeight
        let blockHeight = max(isCompact ? 20 : 24, rawHeight)
        let elapsedSeconds = isResizing ? (effectiveDurationMinutes * 60) : block.clippedEnd.timeIntervalSince(block.clippedStart)

        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                selectedTask = block.task
            }
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 3)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if block.isRunning {
                            Circle()
                                .fill(color)
                                .frame(width: 5, height: 5)
                        }
                        Text(block.task.title)
                            .font(.system(isCompact ? .caption2 : .caption, design: .rounded).weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if blockHeight >= 34 {
                        Text("\(block.clippedStart.formatted(date: .omitted, time: .shortened)) · \(TimeFormatting.formatCompact(elapsedSeconds))")
                            .font(.system(size: 10, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if !isCompact && blockHeight < 34 {
                    Text(TimeFormatting.formatCompact(elapsedSeconds))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(color)
                }
            }
            .padding(.horizontal, isCompact ? 5 : 8)
            .padding(.vertical, 3)
            .frame(height: blockHeight)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(color.opacity(block.isRunning || isResizing ? 0.26 : 0.16))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(color.opacity(block.isRunning || isResizing ? 0.85 : 0.45), lineWidth: 1)
            )
            .overlay(alignment: .bottom) {
                if !block.isRunning {
                    Capsule()
                        .fill(Color.primary.opacity(isResizing ? 0.75 : 0.28))
                        .frame(width: isCompact ? 18 : 28, height: 3)
                        .padding(.bottom, 2)
                        .frame(maxWidth: .infinity, minHeight: 10, alignment: .bottom)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 3)
                                .onChanged { value in
                                    resizingSessionID = block.session.id
                                    let deltaMinutes = Double(value.translation.height / hourHeight) * 60.0
                                    let rawEnd = block.startMinuteOfDay + block.durationMinutes + deltaMinutes
                                    let snapped = Int((rawEnd / 15.0).rounded()) * 15
                                    resizingEndMinute = max(Int(block.startMinuteOfDay) + 15, min(24 * 60, snapped))
                                }
                                .onEnded { _ in
                                    if let endMinute = resizingEndMinute {
                                        let dayStart = calendar.startOfDay(for: day)
                                        let newEnd = calendar.date(byAdding: .minute, value: endMinute, to: dayStart) ?? block.clippedEnd
                                        let safeEnd = max(block.session.startTime.addingTimeInterval(60), newEnd)
                                        timerEngine.updateSession(block.session, startTime: block.session.startTime, endTime: safeEnd)
                                    }
                                    resizingSessionID = nil
                                    resizingEndMinute = nil
                                }
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            let isRunning = timerEngine.isRunning(block.task)
            Button {
                timerEngine.toggle(task: block.task)
            } label: {
                Label(isRunning ? "Pause Timer" : "Start Timer", systemImage: isRunning ? "pause.fill" : "play.fill")
            }

            Button {
                timerEngine.toggleCompletion(for: block.task)
            } label: {
                Label(block.task.isCompleted ? "Reopen Task" : "Mark Complete", systemImage: block.task.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }

            Button {
                selectedTask = block.task
            } label: {
                Label("Open Task Details", systemImage: "sidebar.right")
            }

            Divider()

            Button {
                selectedTask = timerEngine.duplicateTask(block.task)
            } label: {
                Label("Duplicate Task", systemImage: "plus.square.on.square")
            }

            if !block.isRunning {
                Divider()
                Button(role: .destructive) {
                    timerEngine.deleteSession(block.session)
                } label: {
                    Label("Delete Session", systemImage: "trash")
                }
            }
        }
        .offset(y: topOffset)
    }

    private func dragToLogGesture(for day: Date) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let startMin = TimelineLayoutHelper.snappedMinuteOfDay(forY: value.startLocation.y, hourHeight: hourHeight)
                let endMin = TimelineLayoutHelper.snappedMinuteOfDay(forY: value.location.y, hourHeight: hourHeight)
                dragDay = day
                dragStartMinute = startMin
                dragEndMinute = endMin
            }
            .onEnded { value in
                let sMin = TimelineLayoutHelper.snappedMinuteOfDay(forY: value.startLocation.y, hourHeight: hourHeight)
                let eMin = TimelineLayoutHelper.snappedMinuteOfDay(forY: value.location.y, hourHeight: hourHeight)
                let low = min(sMin, eMin)
                let high = max(low + 15, max(sMin, eMin))
                let dayStart = calendar.startOfDay(for: day)
                if let start = calendar.date(byAdding: .minute, value: low, to: dayStart),
                   let end = calendar.date(byAdding: .minute, value: high, to: dayStart) {
                    pendingManualLogSlot = ManualLogSlot(day: dayStart, startTime: start, endTime: end)
                }
                dragDay = nil
                dragStartMinute = nil
                dragEndMinute = nil
            }
    }

    private func dragPreviewBlock(startMinute: Int, endMinute: Int, isCompact: Bool) -> some View {
        let low = startMinute
        let high = max(low + 15, endMinute)
        let topOffset = CGFloat(Double(low) / 60.0) * hourHeight
        let height = max(20, CGFloat(Double(high - low) / 60.0) * hourHeight)
        let dayStart = calendar.startOfDay(for: dragDay ?? anchorDate)
        let start = calendar.date(byAdding: .minute, value: low, to: dayStart) ?? dayStart
        let end = calendar.date(byAdding: .minute, value: high, to: dayStart) ?? dayStart

        return HStack {
            Text(isCompact
                 ? "\(high - low)m"
                 : "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.14)))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(Color.primary.opacity(0.65))
        )
        .offset(y: topOffset)
    }

    private func scrollToTargetHour(proxy: ScrollViewProxy) {
        let currentHour = calendar.component(.hour, from: .now)
        let targetHour = max(0, min(18, currentHour > 6 ? currentHour - 2 : 8))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            proxy.scrollTo("hour-\(targetHour)", anchor: .top)
        }
    }

    private func formatHourLabel(_ hour: Int) -> String {
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(.dateTime.hour())
    }

    private func orderedWeekdaySymbols() -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        let firstWeekdayIndex = max(0, calendar.firstWeekday - 1)
        return Array(symbols[firstWeekdayIndex...] + symbols[..<firstWeekdayIndex])
    }

    private func monthGridDates(for monthDate: Date) -> [Date?] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: monthDate),
              let dayRange = calendar.range(of: .day, in: .month, for: monthDate) else {
            return []
        }

        let firstWeekdayOfMonth = calendar.component(.weekday, from: monthInterval.start)
        let leadingEmpty = (firstWeekdayOfMonth - calendar.firstWeekday + 7) % 7

        var cells: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for day in dayRange {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: monthInterval.start) {
                cells.append(date)
            }
        }
        while cells.count % 7 != 0 {
            cells.append(nil)
        }
        return cells
    }

    private var sidebarFilteredTasks: [TaskItem] {
        var base = allTasks.filter { !$0.isArchived && !$0.isCompleted }
        if sidebarScope == .today {
            base = base.filter { $0.isToday }
        }
        let query = sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || ($0.project?.name.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var calendarTaskSidebar: some View {
        let items = sidebarFilteredTasks
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Tasks")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("\(items.count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    ForEach(SidebarTaskScope.allCases) { scope in
                        let isSelected = sidebarScope == scope
                        Button {
                            withAnimation(.snappy(duration: 0.16)) {
                                sidebarScope = scope
                            }
                        } label: {
                            Text(scope.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isSelected ? themeManager.accentForeground(for: colorScheme) : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? themeManager.accentFill(for: colorScheme) : Color.clear)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(Color.primary.opacity(0.05)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                TextField("Search tasks...", text: $sidebarSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !sidebarSearch.isEmpty {
                    Button {
                        sidebarSearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )
            .padding(.horizontal, 12)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    Text(sidebarScope == .today ? "No Today tasks" : "No matching tasks")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(items) { task in
                            sidebarTaskRow(task)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }

                HStack(spacing: 4) {
                    Image(systemName: "hand.draw")
                        .font(.system(size: 9.5))
                    Text("Drag onto timeline to log 30m")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .overlay(alignment: .top) {
                    Divider().opacity(0.3)
                }
            }
        }
        .frame(width: 236)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private func weekDayHeaderCell(day: Date, now: Date) -> some View {
        let isToday = calendar.isDateInToday(day)
        let isHovered = hoveredWeekDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let dayTotal = dayTrackedDuration(for: day, now: now)
        let dayDue = dueTasks(on: day)
        let pillFill: Color = isToday ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(isHovered ? 0.08 : 0)
        let cardFill: Color = isToday ? Color.primary.opacity(0.065) : (isHovered ? Color.primary.opacity(0.035) : Color.clear)

        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(isToday ? .primary : .secondary)

                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isToday ? themeManager.accentForeground(for: colorScheme) : .primary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(pillFill))
            }

            HStack(spacing: 4) {
                if dayTotal > 0 {
                    Text(TimeFormatting.formatCompact(dayTotal))
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isToday ? .primary : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                if !dayDue.isEmpty {
                    Text("\(dayDue.count) due")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                }
            }
            .frame(height: 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isToday ? ZeroInUI.hairlineBorder : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            hoveredWeekDay = hovering ? day : (hoveredWeekDay == day ? nil : hoveredWeekDay)
        }
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) {
                anchorDate = day
                mode = .day
            }
        }
    }

    private func sidebarTaskRow(_ task: TaskItem) -> some View {
        let isRunning = timerEngine.isRunning(task)
        let isSelected = selectedTask?.id == task.id
        let isHovered = hoveredSidebarTaskID == task.id
        let tracked = task.totalDuration(at: timerEngine.currentTime)
        let rowFill: Color = isRunning
            ? Color.primary.opacity(0.09)
            : (isSelected ? Color.primary.opacity(0.065) : Color.primary.opacity(isHovered ? 0.045 : 0.02))
        let rowBorder: Color = isSelected
            ? Color.primary.opacity(0.65)
            : (isRunning ? Color.primary.opacity(0.30) : (isHovered ? Color.primary.opacity(0.16) : ZeroInUI.hairlineBorder))

        return HStack(spacing: 8) {
            Button {
                timerEngine.toggle(task: task)
            } label: {
                ZStack {
                    Circle()
                        .fill(isRunning ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(isHovered ? 0.12 : 0.06))
                        .frame(width: 22, height: 22)

                    Image(systemName: isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isRunning ? themeManager.accentForeground(for: colorScheme) : (isHovered ? .primary : .secondary))
                        .offset(x: isRunning ? 0 : 0.5)
                }
            }
            .buttonStyle(.plain)
            .help(isRunning ? "Pause timer" : "Start timer")

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 11.5, weight: isRunning ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if let project = task.project {
                        Text(project.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let symbol = task.priority.symbolName {
                        Image(systemName: symbol)
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(task.priority.tintColor)
                    }
                    if task.isToday {
                        Image(systemName: "star.fill")
                            .font(.system(size: 7.5))
                            .foregroundStyle(.primary.opacity(0.8))
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            } else if tracked > 0 {
                Text(TimeFormatting.formatCompact(tracked))
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isRunning ? .primary : .tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(rowFill))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(rowBorder, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovering in
            hoveredSidebarTaskID = hovering ? task.id : (hoveredSidebarTaskID == task.id ? nil : hoveredSidebarTaskID)
        }
        .onTapGesture {
            selectedTask = task
        }
        .contextMenu {
            Button {
                timerEngine.toggle(task: task)
            } label: {
                Label(isRunning ? "Pause Timer" : "Start Timer", systemImage: isRunning ? "pause.fill" : "play.fill")
            }

            Button {
                timerEngine.toggleCompletion(for: task)
            } label: {
                Label(task.isCompleted ? "Reopen Task" : "Mark Complete", systemImage: task.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }

            Button {
                task.isToday.toggle()
                timerEngine.saveContext()
            } label: {
                Label(task.isToday ? "Remove from Today" : "Add to Today", systemImage: task.isToday ? "star.slash" : "star.fill")
            }

            Button {
                timerEngine.addManualSession(
                    to: task,
                    startTime: Date().addingTimeInterval(-1800),
                    endTime: Date()
                )
            } label: {
                Label("Log 30m Now", systemImage: "clock.badge.checkmark")
            }

            Divider()

            Button {
                selectedTask = timerEngine.duplicateTask(task)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }

            Button {
                timerEngine.archiveTask(task)
            } label: {
                Label("Move to Archive", systemImage: "archivebox")
            }

            Divider()

            Button(role: .destructive) {
                timerEngine.deleteTask(task)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .draggable(task.id.uuidString)
    }

    private func handleTaskDrop(taskID: UUID, on day: Date, startMinute: Int) {
        dropPreviewDay = nil
        dropPreviewMinute = nil
        guard let task = allTasks.first(where: { $0.id == taskID }) else { return }
        let dayStart = calendar.startOfDay(for: day)
        let clampedStart = max(0, min(24 * 60 - 15, startMinute))
        let endMinute = min(24 * 60, clampedStart + 30)
        guard let start = calendar.date(byAdding: .minute, value: clampedStart, to: dayStart),
              let end = calendar.date(byAdding: .minute, value: endMinute, to: dayStart) else {
            return
        }
        timerEngine.addManualSession(to: task, startTime: start, endTime: end)
        selectedTask = task
    }
}

private struct TimelineDropDelegate: DropDelegate {
    let day: Date
    let hourHeight: CGFloat
    let calendar: Calendar
    let onHoverMinute: (Int) -> Void
    let onExit: () -> Void
    let onDropTaskID: (UUID, Int) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let minute = TimelineLayoutHelper.snappedMinuteOfDay(forY: info.location.y, hourHeight: hourHeight)
        onHoverMinute(minute)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        onExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        let minute = TimelineLayoutHelper.snappedMinuteOfDay(forY: info.location.y, hourHeight: hourHeight)
        let providers = info.itemProviders(for: [.utf8PlainText, .plainText])
        guard let provider = providers.first else {
            onExit()
            return false
        }
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let str = item as? String,
                  let uuid = UUID(uuidString: str.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                Task { @MainActor in onExit() }
                return
            }
            Task { @MainActor in
                onDropTaskID(uuid, minute)
            }
        }
        return true
    }
}

private struct ManualTimelineLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    let slot: ManualLogSlot
    let tasks: [TaskItem]

    @State private var selectedTaskID: UUID?
    @State private var newTaskTitle = ""

    init(slot: ManualLogSlot, tasks: [TaskItem]) {
        self.slot = slot
        self.tasks = tasks
        _selectedTaskID = State(initialValue: tasks.first?.id)
    }

    private var canSave: Bool {
        !newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedTaskID != nil
    }

    var body: some View {
        ZStack {
            AmbientBoardBackground(gradientEndRadius: 240, bottomOpacityScale: 0.7)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log Focus Session")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                        Text("\(slot.day.formatted(date: .abbreviated, time: .omitted)) · \(slot.startTime.formatted(date: .omitted, time: .shortened)) – \(slot.endTime.formatted(date: .omitted, time: .shortened))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }

                VStack(alignment: .leading, spacing: 10) {
                    TextField("Or create a new task...", text: $newTaskTitle)
                        .textFieldStyle(.plain)
                        .font(.callout.weight(.medium))

                    if !tasks.isEmpty && newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider().opacity(0.35)
                        HStack {
                            Text("Task")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                ForEach(tasks) { task in
                                    Button {
                                        selectedTaskID = task.id
                                    } label: {
                                        Label(task.title, systemImage: selectedTaskID == task.id ? "checkmark" : "")
                                    }
                                }
                            } label: {
                                let selectedTitle = tasks.first(where: { $0.id == selectedTaskID })?.title ?? "Select task"
                                StyledMenuPillLabel(title: selectedTitle, symbol: "checklist", symbolTint: .secondary)
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius).fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))

                    Button("Log Session") {
                        let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let targetTask: TaskItem?
                        if !trimmed.isEmpty {
                            targetTask = timerEngine.createTask(rawInput: trimmed, markToday: false)
                        } else {
                            targetTask = tasks.first(where: { $0.id == selectedTaskID })
                        }
                        if let targetTask {
                            timerEngine.addManualSession(to: targetTask, startTime: slot.startTime, endTime: slot.endTime)
                        }
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }
}
