import SwiftData
import SwiftUI

enum MenuBarTaskFilter: String, CaseIterable, Identifiable {
    case today = "Today"
    case all = "All"
    case inProgress = "In Progress"

    var id: String { rawValue }
}

struct MenuBarPopoverView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(AutoTrackingService.self) private var autoTrackingService
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(
        filter: #Predicate<TaskItem> { !$0.isCompleted && !$0.isArchived },
        sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)]
    )
    private var incompleteTasks: [TaskItem]

    @Query(
        filter: #Predicate<Project> { !$0.isArchived },
        sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)]
    )
    private var projects: [Project]

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    let openMainWindow: () -> Void
    var arrowOffsetFromCenter: CGFloat = 0

    @State private var quickAddText = ""
    @State private var selectedFilter: MenuBarTaskFilter = .today
    @State private var selectedProjectID: UUID? = nil
    @State private var filterUnassignedOnly = false
    @State private var pulseAnimation = false
    @FocusState private var isQuickAddFocused: Bool

    private var todayTrackedDuration: TimeInterval {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        let now = timerEngine.currentTime
        return allSessions
            .filter { $0.startTime >= startOfToday }
            .reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
    }

    private var filteredTasks: [TaskItem] {
        let byTab: [TaskItem]
        switch selectedFilter {
        case .today:
            byTab = incompleteTasks.filter { $0.isIncludedInToday }
        case .all:
            byTab = incompleteTasks
        case .inProgress:
            byTab = incompleteTasks.filter { $0.status == .inProgress || timerEngine.isRunning($0) }
        }

        if filterUnassignedOnly {
            return byTab.filter { $0.project == nil }
        }
        if let selectedProjectID {
            return byTab.filter { $0.project?.id == selectedProjectID }
        }
        return byTab
    }

    private var orderedTasksForDisplay: [TaskItem] {
        filteredTasks.sorted { lhs, rhs in
            let lRunning = timerEngine.isRunning(lhs)
            let rRunning = timerEngine.isRunning(rhs)
            if lRunning != rRunning { return lRunning }
            if lhs.status != rhs.status { return lhs.status.rawValue > rhs.status.rawValue }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private var bentoGroups: [(key: String, project: Project?, title: String, tasks: [TaskItem])] {
        var groups: [(key: String, project: Project?, title: String, tasks: [TaskItem])] = []
        for project in projects {
            let matches = orderedTasksForDisplay.filter { $0.project?.id == project.id }
            if !matches.isEmpty {
                groups.append((key: project.id.uuidString, project: project, title: project.name, tasks: matches))
            }
        }
        let unassigned = orderedTasksForDisplay.filter { $0.project == nil }
        if !unassigned.isEmpty {
            groups.append((key: "unassigned", project: nil, title: "Unassigned", tasks: unassigned))
        }
        return groups
    }

    private var activeProjectTagQuery: String? {
        guard let hashIndex = quickAddText.lastIndex(of: "#") else { return nil }
        let afterHash = quickAddText[quickAddText.index(after: hashIndex)...]
        guard !afterHash.contains(" ") else { return nil }
        return String(afterHash)
    }

    private var matchingProjectsForTag: [Project] {
        guard let query = activeProjectTagQuery else { return [] }
        if query.isEmpty {
            return Array(projects.prefix(5))
        }
        return Array(projects.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(5))
    }

    private var selectedProjectLabel: String {
        if filterUnassignedOnly { return "Unassigned" }
        if let id = selectedProjectID,
           let project = projects.first(where: { $0.id == id }) {
            return project.name
        }
        return "All Projects"
    }

    private let trayCornerRadius: CGFloat = 16
    private let arrowHeight: CGFloat = 9
    private let arrowWidth: CGFloat = 20

    var body: some View {
        let trayShape = MenuBarTrayShape(
            cornerRadius: trayCornerRadius,
            arrowHeight: arrowHeight,
            arrowWidth: arrowWidth,
            arrowOffsetFromCenter: arrowOffsetFromCenter
        )

        VStack(spacing: 0) {
            Color.clear.frame(height: arrowHeight)

            topHeaderBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            quickAddBar
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                .animation(.snappy(duration: 0.18), value: matchingProjectsForTag.map(\.id))

            filterStrip
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

            Divider()
                .opacity(0.45)

            if orderedTasksForDisplay.isEmpty {
                emptyStateView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else if selectedProjectID != nil || filterUnassignedOnly {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                selectedProjectID = nil
                                filterUnassignedOnly = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.caption2.weight(.bold))
                                Text("All Project Tiles")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(TactileButtonStyle())
                        .padding(.horizontal, 4)

                        LazyVStack(spacing: 2) {
                            ForEach(orderedTasksForDisplay) { task in
                                MenuBarTaskRow(task: task, onOpenInApp: openTaskInApp)
                            }
                        }
                        .animation(ZeroInMotion.easeInCubic, value: orderedTasksForDisplay.map(\.id))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(bentoGroups, id: \.key) { group in
                            MenuBarBentoTile(
                                project: group.project,
                                title: group.title,
                                tasks: group.tasks,
                                onExpand: {
                                    withAnimation(ZeroInMotion.easeInCubic) {
                                        if let project = group.project {
                                            filterUnassignedOnly = false
                                            selectedProjectID = project.id
                                        } else {
                                            selectedProjectID = nil
                                            filterUnassignedOnly = true
                                        }
                                    }
                                },
                                onOpenTask: openTaskInApp
                            )
                        }
                    }
                    .animation(ZeroInMotion.easeInCubic, value: orderedTasksForDisplay.map(\.id))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.asymmetric(
                    insertion: .move(edge: .leading).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
            }

            if autoTrackingService.isEnabled {
                autoTrackingStatusBar
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, timerEngine.activeTask == nil ? 6 : 0)
            }

            if let activeTask = timerEngine.activeTask {
                activeFocusHeroCard(for: activeTask)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if timerEngine.isOnBreak {
                breakHeroCard
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: timerEngine.activeTask?.id)
        .frame(width: 360, height: 460)
        .padding(.bottom, 6)
        .background(AmbientBoardBackground(gradientEndRadius: 220, bottomOpacityScale: 0.72))
        .clipShape(trayShape)
        .overlay(
            trayShape
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
        .preferredColorScheme(themeManager.appearanceMode.colorScheme)
        .tint(themeManager.accentColor)
        .onAppear {
            isQuickAddFocused = true
        }
    }

    private func openTaskInApp(_ task: TaskItem) {
        timerEngine.pendingOpenTaskID = task.id
        openMainWindow()
    }

    private var autoTrackingStatusBar: some View {
        let state = autoTrackingService.state
        let isPaused = autoTrackingService.isManuallyPaused
        let isCompactStrip = timerEngine.activeTask != nil
        let statusText: String = {
            switch state {
            case .off: return "Auto tracking off"
            case .paused: return "Auto tracking paused"
            case .idle: return "Auto tracking · Idle"
            case .tracking(let appName):
                let elapsed = autoTrackingService.activeSession?.elapsedDuration(at: autoTrackingService.currentTime) ?? 0
                return "Auto: \(appName) · \(TimeFormatting.formatCompact(elapsed))"
            case .autoLoggingTask(let taskTitle):
                let elapsed = autoTrackingService.autoStartedTask?.totalDuration(at: timerEngine.currentTime) ?? 0
                return "Auto-logging: \(taskTitle) · \(TimeFormatting.formatCompact(elapsed))"
            }
        }()

        return HStack(spacing: 8) {
            Circle()
                .fill(autoTrackingService.isActivelyRecording ? Color.primary : Color.secondary.opacity(0.45))
                .frame(width: 6, height: 6)

            Text(statusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if autoTrackingService.isAssignToTaskEnabled,
               let assignable = autoTrackingService.latestAssignableSession(),
               !incompleteTasks.isEmpty {
                let elapsed = assignable.elapsedDuration(at: autoTrackingService.currentTime)
                Menu {
                    Section("Assign \(assignable.appName) (\(TimeFormatting.formatCompact(elapsed)))") {
                        ForEach(incompleteTasks.prefix(10)) { task in
                            Button {
                                autoTrackingService.assignSession(assignable, to: task, timerEngine: timerEngine)
                            } label: {
                                if let project = task.project {
                                    Text("\(task.title) · \(project.name)")
                                } else {
                                    Text(task.title)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Assign")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Assign \(assignable.appName) time to a task")
            }

            Button {
                autoTrackingService.togglePause()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(isPaused ? "Resume" : "Pause")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, isCompactStrip ? 4 : 10)
        .padding(.vertical, isCompactStrip ? 2 : 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCompactStrip ? Color.clear : ZeroInUI.cardSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isCompactStrip ? Color.clear : ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private var breakHeroCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(timerEngine.pomodoroPhase.label.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Text("Step away & recharge")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                HStack(spacing: 3) {
                    ForEach(0..<timerEngine.sprintsPerCycle, id: \.self) { idx in
                        Circle()
                            .fill(idx < timerEngine.completedSprintsInCycle ? Color.primary : Color.primary.opacity(0.20))
                            .frame(width: 4.5, height: 4.5)
                    }
                    Text("Sprint \(timerEngine.completedSprintsInCycle)/\(timerEngine.sprintsPerCycle)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 4)
                }
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 6) {
                Text(TimeFormatting.formatClock(timerEngine.breakRemaining))
                    .font(.system(size: 22, weight: .light, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())

                HStack(spacing: 6) {
                    Button("Skip") {
                        timerEngine.skipBreak()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))

                    Button("Resume") {
                        timerEngine.resumeAfterBreak(from: incompleteTasks)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private func activeFocusHeroCard(for activeTask: TaskItem) -> some View {
            let accent = themeManager.accentFill(for: colorScheme)
            let accentFg = themeManager.accentForeground(for: colorScheme)
            return HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(accentFg.opacity(0.45))
                                .frame(width: 12, height: 12)
                                .scaleEffect(pulseAnimation ? 1.45 : 0.85)
                                .opacity(pulseAnimation ? 0.0 : 0.9)
                                .animation(.easeOut(duration: 1.3).repeatForever(autoreverses: false), value: pulseAnimation)
                            Circle()
                                .fill(accentFg)
                                .frame(width: 7, height: 7)
                        }
                        .onAppear { pulseAnimation = true }

                        Text(timerEngine.activeCount > 1
                             ? "\(timerEngine.activeCount) ACTIVE TIMERS"
                             : (activeTask.project?.name.uppercased() ?? "FOCUSING"))
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(accentFg.opacity(0.75))
                            .lineLimit(1)
                    }

                    Text(activeTask.title)
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(accentFg)
                        .lineLimit(1)

                    if timerEngine.focusMode == .pomodoro {
                        HStack(spacing: 6) {
                            HStack(spacing: 3) {
                                ForEach(0..<timerEngine.sprintsPerCycle, id: \.self) { idx in
                                    Circle()
                                        .fill(idx < timerEngine.completedSprintsInCycle ? accentFg : accentFg.opacity(0.28))
                                        .frame(width: 4.5, height: 4.5)
                                }
                            }
                            Text("Total \(TimeFormatting.formatClock(timerEngine.activeTaskCumulativeElapsed))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(accentFg.opacity(0.72))
                        }
                    } else {
                        Text("Session \(TimeFormatting.formatClock(timerEngine.activeSessionElapsed))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(accentFg.opacity(0.72))
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    let heroDuration: TimeInterval = {
                        if timerEngine.focusMode == .pomodoro {
                            if timerEngine.isRunning(activeTask) {
                                return timerEngine.pomodoroRemaining
                            }
                            let lastElapsed = activeTask.sessions.last?.elapsedDuration(at: timerEngine.currentTime) ?? 0
                            return max(0, timerEngine.pomodoroTotalDuration - lastElapsed)
                        }
                        return activeTask.totalDuration(at: timerEngine.currentTime)
                    }()

                    Text(TimeFormatting.formatClock(heroDuration))
                        .font(.system(size: 23, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentFg)

                    HStack(spacing: 6) {
                        Button {
                            timerEngine.pause()
                        } label: {
                            ZStack {
                                if timerEngine.focusMode == .pomodoro {
                                    Circle()
                                        .stroke(accentFg.opacity(0.22), lineWidth: 2)
                                    Circle()
                                        .trim(from: 0, to: timerEngine.pomodoroProgress)
                                        .stroke(accentFg, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(accentFg)
                            }
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(accentFg.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .help("Pause timer")

                        Button {
                            timerEngine.toggleCompletion(for: activeTask)
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(accent)
                                .frame(width: 26, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(accentFg)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Complete task")
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(accent)
            )
    }

    private var topHeaderBar: some View {
            HStack(spacing: 8) {
                Text("Tasks")
                    .font(.system(.headline, design: .rounded).weight(.bold))

                if todayTrackedDuration > 0 || timerEngine.dailyGoalMinutes > 0 {
                    let goalSeconds = TimeInterval(timerEngine.dailyGoalMinutes * 60)
                    let goalText = timerEngine.dailyGoalMinutes > 0
                        ? "· \(TimeFormatting.formatCompact(todayTrackedDuration)) / \(TimeFormatting.formatCompact(goalSeconds))"
                        : "· \(TimeFormatting.formatCompact(todayTrackedDuration)) today"
                    Text(goalText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Menu {
                    Button {
                        timerEngine.focusMode = .stopwatch
                    } label: {
                        Label("Stopwatch", systemImage: timerEngine.focusMode == .stopwatch ? "checkmark" : "stopwatch")
                    }

                    Button {
                        timerEngine.focusMode = .pomodoro
                    } label: {
                        Label("Pomodoro (\(timerEngine.pomodoroMinutes)m)", systemImage: timerEngine.focusMode == .pomodoro ? "checkmark" : "timer")
                    }

                    Divider()

                    ForEach(PomodoroPreset.allCases) { preset in
                        Button {
                            timerEngine.applyPomodoroPreset(preset)
                        } label: {
                            Text(preset.label)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: timerEngine.focusMode.symbolName)
                            .font(.system(size: 11.5, weight: .semibold))
                        if timerEngine.focusMode == .pomodoro {
                            Text("\(timerEngine.pomodoroMinutes)m")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                        }
                    }
                    .foregroundStyle(timerEngine.focusMode == .pomodoro ? themeManager.accentForeground(for: colorScheme) : .secondary)
                    .padding(.horizontal, timerEngine.focusMode == .pomodoro ? 8 : 0)
                    .frame(minWidth: 24, minHeight: 24, maxHeight: 24)
                    .background(
                        Capsule()
                            .fill(timerEngine.focusMode == .pomodoro ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.06))
                    )
                    .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Focus Mode: \(timerEngine.focusMode.label)")

                Button {
                    openMainWindow()
                } label: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open ZeroIn Board (⌘0)")
            }
    }

    private var quickAddBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)

                TextField("New task (#Project @ddmm)...", text: $quickAddText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isQuickAddFocused)
                    .onSubmit {
                        submitQuickAdd(startImmediately: false)
                    }
                    .onKeyPress(.return) {
                        if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                            submitQuickAdd(startImmediately: true)
                            return .handled
                        }
                        return .ignored
                    }

                if !quickAddText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        submitQuickAdd(startImmediately: false)
                    } label: {
                        Text("↵")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(themeManager.accentFill(for: colorScheme)))
                    }
                    .buttonStyle(.plain)
                    .help("Return: Add · ⌘Return: Add & Start")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isQuickAddFocused ? 0.07 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isQuickAddFocused ? Color.primary.opacity(0.55) : Color.primary.opacity(0.10), lineWidth: isQuickAddFocused ? 1.25 : 1)
            )
            .animation(.easeInOut(duration: 0.15), value: isQuickAddFocused)

            if !matchingProjectsForTag.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(matchingProjectsForTag) { project in
                            Button {
                                applyProjectTagSuggestion(project.name)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Color.primary.opacity(0.6))
                                        .frame(width: 6, height: 6)
                                    Text("#\(project.name)")
                                        .font(.caption2.weight(.medium))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var filterStrip: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(MenuBarTaskFilter.allCases) { tab in
                    let isSelected = selectedFilter == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            selectedFilter = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.09) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            if !projects.isEmpty {
                Menu {
                    Button {
                        selectedProjectID = nil
                        filterUnassignedOnly = false
                    } label: {
                        Label("All Projects", systemImage: selectedProjectID == nil && !filterUnassignedOnly ? "checkmark" : "")
                    }

                    Button {
                        selectedProjectID = nil
                        filterUnassignedOnly = true
                    } label: {
                        Label("Unassigned", systemImage: filterUnassignedOnly ? "checkmark" : "")
                    }

                    Divider()

                    ForEach(projects) { project in
                        Button {
                            filterUnassignedOnly = false
                            selectedProjectID = project.id
                        } label: {
                            Label(project.name, systemImage: selectedProjectID == project.id && !filterUnassignedOnly ? "checkmark" : "")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let id = selectedProjectID,
                           let project = projects.first(where: { $0.id == id }),
                           !filterUnassignedOnly {
                            Circle()
                                .fill(Color.primary.opacity(0.6))
                                .frame(width: 6, height: 6)
                        }
                        Text(selectedProjectLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                    .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(selectedFilter == .inProgress ? "Nothing in progress" : "No tasks here")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text("Add one above or switch filters.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func submitQuickAdd(startImmediately: Bool = false) {
        let defaultProject = projects.first(where: { $0.id == selectedProjectID })
        guard timerEngine.createTask(
            rawInput: quickAddText,
            defaultProject: defaultProject,
            markToday: selectedFilter == .today || true,
            status: startImmediately ? .inProgress : .todo,
            startImmediately: startImmediately
        ) != nil else { return }
        quickAddText = ""
    }

    private func applyProjectTagSuggestion(_ name: String) {
        guard let hashIndex = quickAddText.lastIndex(of: "#") else { return }
        let prefix = String(quickAddText[..<hashIndex])
        let formattedTag = name.contains(" ") ? "#\"\(name)\" " : "#\(name) "
        quickAddText = prefix + formattedTag
    }
}

private struct MenuBarTaskRow: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let task: TaskItem
    var onOpenInApp: ((TaskItem) -> Void)? = nil
    @State private var isHovered = false

    private var isRunning: Bool {
        timerEngine.isRunning(task)
    }

    private var trackedTime: TimeInterval {
        task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
    }

    private var accentColor: Color {
        task.project.map { Color(hex: $0.colorHex) } ?? themeManager.accentColor
    }

    var body: some View {
        HStack(spacing: 9) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(task.isCompleted ? accentColor : (isHovered ? .primary : .secondary))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.callout.weight(isRunning ? .semibold : .regular))
                    .lineLimit(1)

                if task.project != nil || task.status == .inProgress || task.isToday || task.dueDate != nil || !task.subtasks.isEmpty {
                    HStack(spacing: 6) {
                        if let project = task.project {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(hex: project.colorHex))
                                    .frame(width: 5.5, height: 5.5)
                                Text(project.name)
                                    .lineLimit(1)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }

                        if task.status == .inProgress && !isRunning {
                            Text("In Progress")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(ZeroInUI.columnAccent(for: .inProgress))
                        }

                        if let dueDate = task.dueDate {
                            HStack(spacing: 2) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 8))
                                Text(dueDate.formatted(.dateTime.day().month(.abbreviated)))
                            }
                            .font(.caption2)
                            .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) ? .red : .secondary)
                        }

                        if task.isToday {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.primary)
                        }

                        if let subProgress = task.subtaskProgressLabel {
                            HStack(spacing: 2) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 8))
                                Text(subProgress)
                                    .font(.caption2.monospacedDigit())
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Spacer(minLength: 6)

            if trackedTime > 0 || isRunning {
                Text(isRunning ? TimeFormatting.formatClock(trackedTime) : TimeFormatting.formatCompact(trackedTime))
                    .font(.caption2.monospacedDigit().weight(isRunning ? .semibold : .regular))
                    .contentTransition(.numericText())
                    .foregroundStyle(isRunning ? accentColor : .secondary)
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggle(task: task)
                }
            } label: {
                Image(systemName: isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle((isRunning || isHovered) ? themeManager.accentForeground(for: colorScheme) : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill((isRunning || isHovered) ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .opacity(isRunning || isHovered ? 1.0 : 0.65)
            .help(isRunning ? "Pause timer" : "Start timer")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isRunning ? accentColor.opacity(0.10) : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture(count: 2) {
            onOpenInApp?(task)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
    }
}

private struct MenuBarTrayShape: InsettableShape {
    let cornerRadius: CGFloat
    let arrowHeight: CGFloat
    let arrowWidth: CGFloat
    let arrowOffsetFromCenter: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let top = r.minY + arrowHeight
        let cr = max(4, min(cornerRadius - insetAmount, min(r.width, r.height - arrowHeight) / 2))

        let clampedArrowCenter = max(
            r.minX + cr + arrowWidth / 2 + 4,
            min(r.midX + arrowOffsetFromCenter, r.maxX - cr - arrowWidth / 2 - 4)
        )
        let arrowLeft = clampedArrowCenter - arrowWidth / 2
        let arrowRight = clampedArrowCenter + arrowWidth / 2

        let tipRadius: CGFloat = min(3.2, arrowWidth * 0.14)
        let tipY = r.minY + 1.2
        let shoulderPull = arrowWidth * 0.28

        var path = Path()
        path.move(to: CGPoint(x: r.minX + cr, y: top))
        path.addLine(to: CGPoint(x: arrowLeft, y: top))
        path.addCurve(
            to: CGPoint(x: clampedArrowCenter - tipRadius, y: tipY),
            control1: CGPoint(x: arrowLeft + shoulderPull, y: top),
            control2: CGPoint(x: clampedArrowCenter - tipRadius * 2.1, y: tipY)
        )
        path.addQuadCurve(
            to: CGPoint(x: clampedArrowCenter + tipRadius, y: tipY),
            control: CGPoint(x: clampedArrowCenter, y: r.minY)
        )
        path.addCurve(
            to: CGPoint(x: arrowRight, y: top),
            control1: CGPoint(x: clampedArrowCenter + tipRadius * 2.1, y: tipY),
            control2: CGPoint(x: arrowRight - shoulderPull, y: top)
        )
        path.addLine(to: CGPoint(x: r.maxX - cr, y: top))
        path.addArc(
            center: CGPoint(x: r.maxX - cr, y: top + cr),
            radius: cr,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cr))
        path.addArc(
            center: CGPoint(x: r.maxX - cr, y: r.maxY - cr),
            radius: cr,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: r.minX + cr, y: r.maxY))
        path.addArc(
            center: CGPoint(x: r.minX + cr, y: r.maxY - cr),
            radius: cr,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: r.minX, y: top + cr))
        path.addArc(
            center: CGPoint(x: r.minX + cr, y: top + cr),
            radius: cr,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

private struct MenuBarBentoTile: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let project: Project?
    let title: String
    let tasks: [TaskItem]
    let onExpand: () -> Void
    var onOpenTask: ((TaskItem) -> Void)? = nil

    private var accentColor: Color {
        project.map { Color(hex: $0.colorHex) } ?? themeManager.accentColor
    }

    private var totalDuration: TimeInterval {
        let now = timerEngine.currentTime
        return tasks.reduce(0) { $0 + $1.totalDuration(at: timerEngine.isRunning($1) ? now : .now) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onExpand) {
                HStack(spacing: 6) {
                    Image(systemName: project?.iconName ?? "tray")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(project != nil ? accentColor : .secondary)

                    Text(title)
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("\(tasks.count)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(accentColor.opacity(0.14)))

                    Spacer()

                    if totalDuration > 0 {
                        Text(TimeFormatting.formatCompact(totalDuration))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().opacity(0.35)

            VStack(spacing: 2) {
                ForEach(tasks.prefix(3)) { task in
                    MenuBarTaskRow(task: task, onOpenInApp: onOpenTask)
                }
            }

            if tasks.count > 3 {
                Button(action: onExpand) {
                    Text("View all \(tasks.count) tasks →")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(hex: "#161B24").opacity(0.28) : Color.white.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
        .tactileInteractive(hoverScale: 1.015)
    }
}
