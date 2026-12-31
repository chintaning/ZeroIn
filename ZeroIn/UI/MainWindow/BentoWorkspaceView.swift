import SwiftData
import SwiftUI

enum BentoWorkspaceTab: String, CaseIterable, Identifiable {
    case focusToday = "Today"
    case allProjects = "Projects"
    case calendar = "Calendar"
    case insights = "Insights"
    case history = "History"

    var id: String { rawValue }
}

enum WorkspaceDisplayMode: String, CaseIterable, Identifiable {
    case tiles = "Tiles"
    case kanban = "Kanban"
    case queue = "Focus Queue"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .tiles: return "square.grid.2x2"
        case .kanban: return "rectangle.split.3x1"
        case .queue: return "list.bullet.indent"
        }
    }
}

enum BentoPriorityFilter: String, CaseIterable, Identifiable {
    case all = "All Priorities"
    case high = "High"
    case medium = "Medium"
    case low = "Low"
    case none = "None"

    var id: String { rawValue }
}

enum BentoDueFilter: String, CaseIterable, Identifiable {
    case all = "Any Due Date"
    case overdue = "Overdue"
    case dueToday = "Due Today"
    case upcoming = "Upcoming"
    case noDueDate = "No Due Date"

    var id: String { rawValue }
}

enum BentoStatusFilter: String, CaseIterable, Identifiable {
    case all = "All Statuses"
    case todo = "To Do"
    case inProgress = "In Progress"

    var id: String { rawValue }
}

enum BentoSortOption: String, CaseIterable, Identifiable {
    case defaultOrder = "Default"
    case priority = "Priority"
    case dueDate = "Due Date"
    case trackedTime = "Most Time"

    var id: String { rawValue }
}

struct BentoWorkspaceView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)])
    private var projects: [Project]

    @Query(sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)])
    private var allTasks: [TaskItem]

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    @Binding var selectedTask: TaskItem?
    let onNewTask: (Project?) -> Void
    let onNewProject: () -> Void
    let onEditProject: (Project) -> Void

    @State private var activeTab: BentoWorkspaceTab = .focusToday
    @AppStorage("zeroin.viewMode.today") private var todayViewModeRaw: String = WorkspaceDisplayMode.tiles.rawValue
    @AppStorage("zeroin.viewMode.projects") private var projectsViewModeRaw: String = WorkspaceDisplayMode.tiles.rawValue
    @State private var expandedProjectID: UUID?
    @State private var showingUnassignedExpanded = false
    @State private var showCompletedInProject = false
    @State private var searchText = ""
    @State private var priorityFilter: BentoPriorityFilter = .all
    @State private var dueFilter: BentoDueFilter = .all
    @State private var statusFilter: BentoStatusFilter = .all
    @State private var sortOption: BentoSortOption = .defaultOrder
    @State private var pulseAnimation = false
    @State private var isShowingWrapUpSheet = false
    @State private var undoKeyMonitor: Any?
    @State private var aiSearchAnswer: String?
    @State private var isRunningAISearch = false
    @FocusState private var isSearchFocused: Bool
    @Namespace private var tabBarNamespace
    @Namespace private var modeBarNamespace

    private var activeFilterCount: Int {
        var count = 0
        if priorityFilter != .all { count += 1 }
        if dueFilter != .all { count += 1 }
        if statusFilter != .all { count += 1 }
        if sortOption != .defaultOrder { count += 1 }
        return count
    }

    private var hasActiveTaskFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || activeFilterCount > 0
    }

    private var activeProjects: [Project] {
        projects
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
    }

    private var todayTrackedDuration: TimeInterval {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        let now = timerEngine.currentTime
        return allSessions
            .filter { $0.startTime >= startOfToday }
            .reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
    }

    private var incompleteTasks: [TaskItem] {
        allTasks.filter { !$0.isCompleted && !$0.isArchived }
    }

    private func taskCounts(for project: Project?) -> (completed: Int, total: Int) {
        let base = allTasks.filter { task in
            guard !task.isArchived else { return false }
            if let project {
                return task.project?.id == project.id
            } else {
                return task.project == nil
            }
        }
        let scoped = activeTab == .focusToday ? base.filter { $0.isIncludedInToday } : base
        let completed = scoped.filter(\.isCompleted).count
        return (completed, scoped.count)
    }

    private func tasks(for project: Project?) -> [TaskItem] {
        let base = incompleteTasks.filter { task in
            if let project {
                return task.project?.id == project.id
            } else {
                return task.project == nil
            }
        }

        let scoped: [TaskItem]
        if activeTab == .focusToday {
            scoped = base.filter { $0.isIncludedInToday }
        } else {
            scoped = base
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNaturalQuestion = Self.isNaturalLanguageQuestion(query)
        let startOfToday = Calendar.current.startOfDay(for: .now)
        let endOfToday = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday) ?? .now

        let filtered = scoped.filter { task in
            if !query.isEmpty && !isNaturalQuestion {
                let matchesTitle = task.title.localizedCaseInsensitiveContains(query)
                let matchesNotes = task.notes.localizedCaseInsensitiveContains(query)
                let matchesProject = project?.name.localizedCaseInsensitiveContains(query) ?? false
                if !matchesTitle && !matchesNotes && !matchesProject { return false }
            }

            switch priorityFilter {
            case .all: break
            case .high: if task.priority != .high { return false }
            case .medium: if task.priority != .medium { return false }
            case .low: if task.priority != .low { return false }
            case .none: if task.priority != .none { return false }
            }

            switch statusFilter {
            case .all: break
            case .todo: if task.status != .todo { return false }
            case .inProgress: if task.status != .inProgress { return false }
            }

            switch dueFilter {
            case .all: break
            case .overdue:
                guard let due = task.dueDate, due < startOfToday else { return false }
            case .dueToday:
                guard let due = task.dueDate, due >= startOfToday, due < endOfToday else { return false }
            case .upcoming:
                guard let due = task.dueDate, due >= endOfToday else { return false }
            case .noDueDate:
                if task.dueDate != nil { return false }
            }

            return true
        }

        return filtered.sorted { lhs, rhs in
            let lRunning = timerEngine.isRunning(lhs)
            let rRunning = timerEngine.isRunning(rhs)
            if lRunning != rRunning { return lRunning }

            switch sortOption {
            case .defaultOrder:
                if lhs.status != rhs.status { return lhs.status.rawValue > rhs.status.rawValue }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            case .priority:
                if lhs.priority.rawValue != rhs.priority.rawValue { return lhs.priority.rawValue > rhs.priority.rawValue }
                return lhs.createdAt < rhs.createdAt
            case .dueDate:
                switch (lhs.dueDate, rhs.dueDate) {
                case let (l?, r?): if l != r { return l < r }
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): break
                }
                return lhs.createdAt < rhs.createdAt
            case .trackedTime:
                let now = timerEngine.currentTime
                let lDur = lhs.totalDuration(at: now)
                let rDur = rhs.totalDuration(at: now)
                if lDur != rDur { return lDur > rDur }
                return lhs.createdAt < rhs.createdAt
            }
        }
    }

    private var currentDisplayMode: WorkspaceDisplayMode {
        let raw = activeTab == .focusToday ? todayViewModeRaw : projectsViewModeRaw
        return WorkspaceDisplayMode(rawValue: raw) ?? .tiles
    }

    private func setCurrentDisplayMode(_ mode: WorkspaceDisplayMode) {
        if activeTab == .focusToday {
            todayViewModeRaw = mode.rawValue
        } else if activeTab == .allProjects {
            projectsViewModeRaw = mode.rawValue
        }
    }

    private func scopedTasksForBoardOrQueue(project: Project?, unassignedOnly: Bool = false) -> [TaskItem] {
        var result = allTasks.filter { !$0.isArchived }

        if activeTab == .focusToday {
            result = result.filter { $0.isIncludedInToday }
        } else if let project {
            result = result.filter { $0.project?.id == project.id }
        } else if unassignedOnly {
            result = result.filter { $0.project == nil }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.notes.localizedCaseInsensitiveContains(query)
                    || ($0.project?.name.localizedCaseInsensitiveContains(query) ?? false)
            }
        }

        if priorityFilter != .all {
            result = result.filter { task in
                switch priorityFilter {
                case .all: return true
                case .high: return task.priority == .high
                case .medium: return task.priority == .medium
                case .low: return task.priority == .low
                case .none: return task.priority == .none
                }
            }
        }

        let todayStart = Calendar.current.startOfDay(for: .now)
        let tomorrowStart = Calendar.current.date(byAdding: .day, value: 1, to: todayStart) ?? .now
        if dueFilter != .all {
            result = result.filter { task in
                switch dueFilter {
                case .all: return true
                case .overdue: return task.dueDate.map { $0 < todayStart } ?? false
                case .dueToday: return task.dueDate.map { $0 >= todayStart && $0 < tomorrowStart } ?? false
                case .upcoming: return task.dueDate.map { $0 >= tomorrowStart } ?? false
                case .noDueDate: return task.dueDate == nil
                }
            }
        }

        return result
    }

    private var expandedProject: Project? {
        guard let expandedProjectID else { return nil }
        return projects.first(where: { $0.id == expandedProjectID })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBar
                    .padding(.top, 36)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)

                Divider()
                    .opacity(0.45)

                if let aiSearchAnswer, !aiSearchAnswer.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(aiSearchAnswer)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                self.aiSearchAnswer = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ZeroInUI.cardSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Group {
                    if activeTab == .history {
                        HistoryView(showSidebarToggle: false)
                            .transition(.opacity)
                    } else if activeTab == .insights {
                        InsightsView(onOpenToday: {
                            selectTab(.focusToday)
                        })
                        .transition(.opacity)
                    } else if activeTab == .calendar {
                        CalendarTimelineView(selectedTask: $selectedTask)
                            .transition(.opacity)
                    } else if currentDisplayMode == .kanban {
                        KanbanBoardView(
                            tasks: scopedTasksForBoardOrQueue(
                                project: expandedProject,
                                unassignedOnly: showingUnassignedExpanded
                            ),
                            showProjectBadge: expandedProject == nil && !showingUnassignedExpanded,
                            defaultProject: expandedProject,
                            markTodayOnAdd: activeTab == .focusToday,
                            selectedTask: $selectedTask
                        )
                        .transition(.opacity)
                    } else if currentDisplayMode == .queue {
                        FocusQueueView(
                            tasks: scopedTasksForBoardOrQueue(
                                project: expandedProject,
                                unassignedOnly: showingUnassignedExpanded
                            ),
                            showProjectBadge: expandedProject == nil && !showingUnassignedExpanded,
                            emptyTitle: activeTab == .focusToday ? "Nothing queued for Today" : "No tasks in queue",
                            emptySubtitle: "Add a task or star existing ones to focus on them next.",
                            onNewTask: { onNewTask(expandedProject) },
                            selectedTask: $selectedTask
                        )
                        .transition(.opacity)
                    } else if let project = expandedProject {
                        expandedProjectDetail(project: project, tasks: tasks(for: project))
                            .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else if showingUnassignedExpanded {
                        expandedProjectDetail(project: nil, tasks: tasks(for: nil))
                            .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        projectTilesGrid
                            .transition(.opacity.combined(with: .scale(scale: 0.99)))
                    }
                }
                .animation(.snappy(duration: 0.22), value: activeTab)
                .animation(.snappy(duration: 0.22), value: currentDisplayMode)
                .animation(.snappy(duration: 0.22), value: expandedProjectID)
                .animation(.snappy(duration: 0.22), value: showingUnassignedExpanded)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                selectedTask = nil
                isSearchFocused = false
            }

            if let toast = timerEngine.undoToast {
                undoToastPill(toast)
                    .padding(.bottom, (timerEngine.activeTask != nil || timerEngine.isOnBreak) ? 74 : 16)
                    .zIndex(100)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let activeTask = timerEngine.activeTask {
                nowFocusingDock(for: activeTask)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if timerEngine.isOnBreak {
                breakDockCard
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: timerEngine.activeTask?.id)
        .animation(.snappy(duration: 0.2), value: timerEngine.undoToast?.id)
        .onAppear {
            if let tabRaw = timerEngine.pendingOpenTabRawValue,
               let tab = BentoWorkspaceTab(rawValue: tabRaw) {
                timerEngine.pendingOpenTabRawValue = nil
                selectTab(tab)
            }
            if timerEngine.pendingOpenNewTask {
                timerEngine.pendingOpenNewTask = false
                onNewTask(nil)
            }
            DispatchQueue.main.async {
                isSearchFocused = false
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            if undoKeyMonitor == nil {
                undoKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    if mods == .command,
                       event.charactersIgnoringModifiers?.lowercased() == "z",
                       !isEditingText(),
                       timerEngine.undoToast != nil {
                        withAnimation(.snappy(duration: 0.2)) {
                            timerEngine.performUndo()
                        }
                        return nil
                    }
                    return event
                }
            }
        }
        .onChange(of: timerEngine.pendingOpenTabRawValue) { _, newValue in
            guard let newValue, let tab = BentoWorkspaceTab(rawValue: newValue) else { return }
            timerEngine.pendingOpenTabRawValue = nil
            selectTab(tab)
        }
        .onChange(of: timerEngine.pendingOpenNewTask) { _, shouldOpen in
            guard shouldOpen else { return }
            timerEngine.pendingOpenNewTask = false
            onNewTask(nil)
        }
        .onDisappear {
            if let undoKeyMonitor {
                NSEvent.removeMonitor(undoKeyMonitor)
                self.undoKeyMonitor = nil
            }
        }
        .sheet(isPresented: $isShowingWrapUpSheet) {
            WrapUpTodaySheetView()
        }
        .background {
            keyboardShortcutsLayer
        }
        .onMoveCommand { direction in
            guard !isEditingText() else { return }
            switch direction {
            case .down:
                moveTaskSelection(by: 1)
            case .up:
                moveTaskSelection(by: -1)
            default:
                break
            }
        }
        .onExitCommand {
            if isSearchFocused {
                isSearchFocused = false
                NSApp.keyWindow?.makeFirstResponder(nil)
            } else if selectedTask != nil {
                selectedTask = nil
            } else if expandedProjectID != nil || showingUnassignedExpanded {
                withAnimation(.snappy(duration: 0.22)) {
                    expandedProjectID = nil
                    showingUnassignedExpanded = false
                }
            }
        }
    }

    private var visibleNavigableTasks: [TaskItem] {
        if let project = expandedProject {
            return tasks(for: project)
        }
        if showingUnassignedExpanded {
            return tasks(for: nil)
        }
        var collected: [TaskItem] = []
        for project in activeProjects {
            collected.append(contentsOf: tasks(for: project).prefix(4))
        }
        collected.append(contentsOf: tasks(for: nil).prefix(4))
        return collected
    }

    private func isEditingText() -> Bool {
        if isSearchFocused { return true }
        return NSApp.keyWindow?.firstResponder is NSTextView
    }

    private func moveTaskSelection(by delta: Int) {
        let list = visibleNavigableTasks
        guard !list.isEmpty else { return }
        guard let current = selectedTask,
              let idx = list.firstIndex(where: { $0.id == current.id }) else {
            selectedTask = delta >= 0 ? list.first : list.last
            return
        }
        let nextIndex = max(0, min(list.count - 1, idx + delta))
        selectedTask = list[nextIndex]
    }

    private static func isNaturalLanguageQuestion(_ query: String) -> Bool {
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.hasSuffix("?") { return true }
        let triggers = ["how much", "what did", "yesterday", "hours", "time did", "did i"]
        return triggers.contains { lower.contains($0) }
    }

    private func runAISearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, IntelligenceService.shared.isEnabled, !isRunningAISearch else { return }
        isRunningAISearch = true
        let tasksSnapshot = allTasks.filter { !$0.isArchived }
        let sessionsSnapshot = allSessions
        Task { @MainActor in
            defer { isRunningAISearch = false }
            let result = await IntelligenceService.shared.semanticSearchAndAnswer(
                query: trimmed,
                tasks: tasksSnapshot,
                sessions: sessionsSnapshot
            )
            withAnimation(ZeroInMotion.easeInCubic) {
                aiSearchAnswer = result.answer
            }
        }
    }

    private func selectTab(_ tab: BentoWorkspaceTab) {
        withAnimation(.snappy(duration: 0.22)) {
            activeTab = tab
            expandedProjectID = nil
            showingUnassignedExpanded = false
        }
    }

    @ViewBuilder
    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") { selectTab(.focusToday) }
                .keyboardShortcut("1", modifiers: .command)
            Button("") { selectTab(.allProjects) }
                .keyboardShortcut("2", modifiers: .command)
            Button("") { selectTab(.calendar) }
                .keyboardShortcut("3", modifiers: .command)
            Button("") { selectTab(.insights) }
                .keyboardShortcut("4", modifiers: .command)
            Button("") { selectTab(.history) }
                .keyboardShortcut("5", modifiers: .command)
            Button("") {
                if activeTab == .history || activeTab == .calendar || activeTab == .insights {
                    selectTab(.focusToday)
                }
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("") {
                guard !isEditingText() else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.performUndo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("") {
                guard !isEditingText(), let task = selectedTask else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggle(task: task)
                }
            }
            .keyboardShortcut(.space, modifiers: [])

            Button("") {
                guard !isEditingText() else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.performUndo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("") {
                guard !isEditingText(), let task = selectedTask else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    selectedTask = timerEngine.duplicateTask(task)
                }
            }
            .keyboardShortcut("d", modifiers: .command)

            Button("") {
                guard !isEditingText() else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.performUndo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("") {
                guard !isEditingText(), let task = selectedTask else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                Text("ZeroIn")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .fixedSize()
            }

            // Tab Switcher Pill
            HStack(spacing: 2) {
                ForEach(BentoWorkspaceTab.allCases) { tab in
                    let isSelected = activeTab == tab && expandedProjectID == nil && !showingUnassignedExpanded
                    let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
                    let selectedFG: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

                    Button {
                        withAnimation(ZeroInMotion.easeInCubic) {
                            expandedProjectID = nil
                            showingUnassignedExpanded = false
                            activeTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(isSelected ? selectedFG : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(pillFill)
                                        .matchedGeometryEffect(id: "activeWorkspaceTab", in: tabBarNamespace)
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

            if activeTab == .focusToday || activeTab == .allProjects {
                HStack(spacing: 2) {
                    ForEach(WorkspaceDisplayMode.allCases) { mode in
                        let isSelected = currentDisplayMode == mode
                        Button {
                            withAnimation(ZeroInMotion.easeInCubic) {
                                setCurrentDisplayMode(mode)
                            }
                        } label: {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isSelected ? themeManager.accentForeground(for: colorScheme) : .secondary)
                                .frame(width: 26, height: 24)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(themeManager.accentFill(for: colorScheme))
                                            .matchedGeometryEffect(id: "activeDisplayMode", in: modeBarNamespace)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(mode.rawValue)
                    }
                }
                .padding(3)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
            }

            Spacer(minLength: 4)

            // Search Pill
            if activeTab != .history && activeTab != .calendar && activeTab != .insights {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Filter or ask AI...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .frame(minWidth: 105, idealWidth: 145, maxWidth: 170)
                        .focused($isSearchFocused)
                        .onSubmit {
                            runAISearch()
                        }
                    if !searchText.isEmpty {
                        if IntelligenceService.shared.isEnabled {
                            Button {
                                runAISearch()
                            } label: {
                                Image(systemName: isRunningAISearch ? "hourglass" : "sparkles")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Ask AI / Semantic Search")
                        }
                        Button {
                            searchText = ""
                            aiSearchAnswer = nil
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

                // Filter & Sort Menu Pill
                Menu {
                    Menu("Priority") {
                        ForEach(BentoPriorityFilter.allCases) { option in
                            Button {
                                priorityFilter = option
                            } label: {
                                Label(option.rawValue, systemImage: priorityFilter == option ? "checkmark" : "")
                            }
                        }
                    }

                    Menu("Due Date") {
                        ForEach(BentoDueFilter.allCases) { option in
                            Button {
                                dueFilter = option
                            } label: {
                                Label(option.rawValue, systemImage: dueFilter == option ? "checkmark" : "")
                            }
                        }
                    }

                    Menu("Status") {
                        ForEach(BentoStatusFilter.allCases) { option in
                            Button {
                                statusFilter = option
                            } label: {
                                Label(option.rawValue, systemImage: statusFilter == option ? "checkmark" : "")
                            }
                        }
                    }

                    Divider()

                    Menu("Sort By") {
                        ForEach(BentoSortOption.allCases) { option in
                            Button {
                                sortOption = option
                            } label: {
                                Label(option.rawValue, systemImage: sortOption == option ? "checkmark" : "")
                            }
                        }
                    }

                    if activeFilterCount > 0 {
                        Divider()
                        Button("Reset Filters") {
                            withAnimation(.snappy(duration: 0.18)) {
                                priorityFilter = .all
                                dueFilter = .all
                                statusFilter = .all
                                sortOption = .defaultOrder
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 11, weight: .semibold))
                        Text(activeFilterCount > 0 ? "Filter (\(activeFilterCount))" : "Filter")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .opacity(0.75)
                    }
                    .foregroundStyle(activeFilterCount > 0 ? themeManager.accentForeground(for: colorScheme) : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        Capsule().fill(
                            activeFilterCount > 0
                                ? themeManager.accentFill(for: colorScheme)
                                : ZeroInUI.cardSurface(for: colorScheme)
                        )
                    )
                    .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            // Theme Quick Switcher
            Button {
                let modes = AppAppearanceMode.allCases
                if let idx = modes.firstIndex(of: themeManager.appearanceMode) {
                    themeManager.appearanceMode = modes[(idx + 1) % modes.count]
                }
            } label: {
                Image(systemName: themeManager.appearanceMode.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(ZeroInUI.cardSurface(for: colorScheme)))
                    .overlay(Circle().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(TactileButtonStyle())
            .help("Theme: \(themeManager.appearanceMode.label)")

            // New Project
            Button {
                onNewProject()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Project")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(Capsule())
                .fixedSize()
            }
            .buttonStyle(TactileButtonStyle())

            // New Task CTA
            Button {
                onNewTask(expandedProject)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text("New Task")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(Capsule())
                .fixedSize()
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 2D Bento Masonry Grid

    private enum BentoGridItem: Identifiable {
        case todayPulse
        case project(Project)
        case unassigned
        case newProject

        var id: String {
            switch self {
            case .todayPulse: return "todayPulse"
            case .project(let p): return "project-\(p.id.uuidString)"
            case .unassigned: return "unassigned"
            case .newProject: return "newProject"
            }
        }
    }

    private var visibleGridItems: [BentoGridItem] {
        var items: [BentoGridItem] = []
        if activeTab == .focusToday {
            items.append(.todayPulse)
        }
        for project in activeProjects {
            let projectTasks = tasks(for: project)
            let counts = taskCounts(for: project)
            let matchesActiveFilters = !hasActiveTaskFilters || !projectTasks.isEmpty
            if matchesActiveFilters && (activeTab != .focusToday || !projectTasks.isEmpty || counts.total > 0) {
                items.append(.project(project))
            }
        }
        if !tasks(for: nil).isEmpty {
            items.append(.unassigned)
        }
        items.append(.newProject)
        return items
    }

    private var projectTilesGrid: some View {
        GeometryReader { geo in
            let availableWidth = max(320, geo.size.width - 40)
            let columnCount = availableWidth >= 920 ? 3 : (availableWidth >= 600 ? 2 : 1)
            let items = visibleGridItems

            ScrollView {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<columnCount, id: \.self) { colIndex in
                        LazyVStack(spacing: 16) {
                            ForEach(Array(items.enumerated()).filter { $0.offset % columnCount == colIndex }, id: \.element.id) { _, item in
                                gridTileView(for: item)
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .animation(ZeroInMotion.panelEaseInCubic, value: items.map(\.id))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, timerEngine.activeTask != nil ? 90 : 24)

                if activeTab == .focusToday && !hasActiveTaskFilters && items.count <= 1 {
                    todayEmptyStateCard
                        .padding(.horizontal, 20)
                        .padding(.bottom, 24)
                }
            }
        }
    }

    private var todayEmptyStateCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "star.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 3) {
                Text("Your Today list is clear")
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                Text("Add a task for today or star existing tasks from Projects to focus on them next.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button("Browse Projects") {
                    selectTab(.allProjects)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

                Button("New Today Task") {
                    onNewTask(nil)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
    }

    private func undoToastPill(_ toast: TimerEngine.UndoToast) -> some View {
        HStack(spacing: 10) {
            Text(toast.message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Button("Undo") {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.performUndo()
                }
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.bold))
            .foregroundStyle(themeManager.accentForeground(for: colorScheme))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))

            Button {
                timerEngine.dismissUndoToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 7)
        .background(Capsule().fill(ZeroInUI.canvasBackground(for: colorScheme)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.20), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
    }

    @ViewBuilder
    private func gridTileView(for item: BentoGridItem) -> some View {
        switch item {
        case .todayPulse:
            todayPulseTile
        case .project(let project):
            let projectTasks = tasks(for: project)
            let counts = taskCounts(for: project)
            ProjectBentoTile(
                project: project,
                tasks: projectTasks,
                completedCount: counts.completed,
                totalCount: counts.total,
                selectedTask: $selectedTask,
                onExpand: {
                    withAnimation(.snappy(duration: 0.22)) {
                        showCompletedInProject = false
                        expandedProjectID = project.id
                    }
                },
                onAddTask: { onNewTask(project) },
                onEditProject: { onEditProject(project) }
            )
        case .unassigned:
            let unassignedTasks = tasks(for: nil)
            let unassignedCounts = taskCounts(for: nil)
            ProjectBentoTile(
                project: nil,
                tasks: unassignedTasks,
                completedCount: unassignedCounts.completed,
                totalCount: unassignedCounts.total,
                selectedTask: $selectedTask,
                onExpand: {
                    withAnimation(.snappy(duration: 0.22)) {
                        showCompletedInProject = false
                        showingUnassignedExpanded = true
                    }
                },
                onAddTask: { onNewTask(nil) },
                onEditProject: {}
            )
        case .newProject:
            newProjectBentoTile
        }
    }

    private var todayPulseTile: some View {
        let todayTasks = allTasks.filter { !$0.isArchived && $0.isIncludedInToday }
        let completedToday = todayTasks.filter(\.isCompleted).count
        let totalToday = todayTasks.count
        let ratio = totalToday > 0 ? Double(completedToday) / Double(totalToday) : 0
        let percent = Int((ratio * 100).rounded())
        let segmentCount = 22
        let filledSegments = Int((ratio * Double(segmentCount)).rounded())

        return VStack(alignment: .leading, spacing: 14) {
            Button {
                selectTab(.insights)
            } label: {
                HStack {
                    HStack(spacing: 5) {
                        Label("Today's Progress", systemImage: "star.fill")
                            .font(.system(.headline, design: .rounded).weight(.bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer()

                    let goalSeconds = TimeInterval(max(1, timerEngine.dailyGoalMinutes) * 60)
                    let goalRatio = min(1.0, max(0.0, todayTrackedDuration / goalSeconds))
                    let goalLabel = "\(TimeFormatting.formatCompact(todayTrackedDuration)) / \(TimeFormatting.formatCompact(goalSeconds))"
                    HStack(spacing: 6) {
                        Text(goalLabel)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                        Capsule()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 44, height: 5)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(themeManager.accentFill(for: colorScheme))
                                    .frame(width: max(goalRatio > 0 ? 5 : 0, 44 * goalRatio), height: 5)
                            }
                            .clipShape(Capsule())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Focus & Insights dashboard")

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%02d", completedToday))
                    .font(.system(size: 32, weight: .light, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("/ \(String(format: "%02d", totalToday))")
                    .font(.system(.title3, design: .rounded).monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())

                Spacer()

                if totalToday > 0 {
                    Button {
                        isShowingWrapUpSheet = true
                    } label: {
                        Label("Wrap Up", systemImage: "moon.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Review today and roll over remaining tasks")
                }
            }

            HStack(spacing: 10) {
                HStack(spacing: 3.5) {
                    ForEach(0..<segmentCount, id: \.self) { idx in
                        Capsule()
                            .fill(idx < filledSegments ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.14))
                            .frame(width: 4, height: 18)
                    }
                }

                Spacer(minLength: 4)

                Text("\(percent)%")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .contentTransition(.numericText())
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
            }
            .animation(.snappy(duration: 0.22), value: completedToday)
            .animation(.snappy(duration: 0.22), value: totalToday)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private var newProjectBentoTile: some View {
        Button {
            onNewProject()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(themeManager.accentColor)
                Text("New Project Tile")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Group tasks & track project time")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 126)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.25, dash: [6, 5]))
                    .foregroundStyle(Color.primary.opacity(0.16))
            )
            .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Expanded Project Bento View

    private func expandedProjectDetail(project: Project?, tasks: [TaskItem]) -> some View {
        let accent = themeManager.accentFill(for: colorScheme)
        let accentFg = themeManager.accentForeground(for: colorScheme)
        let allProjectTasks = allTasks.filter { task in
            guard !task.isArchived else { return false }
            if let project { return task.project?.id == project.id }
            return task.project == nil
        }
        let completedTasks = allProjectTasks.filter(\.isCompleted)
        let totalCount = allProjectTasks.count
        let completedCount = completedTasks.count
        let ratio = totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
        let percent = Int((ratio * 100).rounded())
        let now = timerEngine.currentTime
        let totalTracked = allProjectTasks.reduce(0.0) { $0 + $1.totalDuration(at: timerEngine.isRunning($1) ? now : .now) }
        let segmentCount = 18
        let filledSegments = Int((ratio * Double(segmentCount)).rounded())

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            expandedProjectID = nil
                            showingUnassignedExpanded = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                            Text("All Projects")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Image(systemName: project?.iconName ?? "tray")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(project?.name ?? "Unassigned")
                            .font(.system(.title2, design: .rounded).weight(.bold))
                        if let notes = project?.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if let project {
                        Button("Edit Project") {
                            onEditProject(project)
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    }
                }

                // 3 Bento Summary Tiles
                HStack(spacing: 14) {
                    // 1. Hero Time + Segmented % Tile
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Time Tracked")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentFg.opacity(0.75))

                        Text(TimeFormatting.formatCompact(totalTracked))
                            .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                            .foregroundStyle(accentFg)

                        HStack(spacing: 10) {
                            HStack(spacing: 3) {
                                ForEach(0..<segmentCount, id: \.self) { idx in
                                    Capsule()
                                        .fill(idx < filledSegments ? accentFg : accentFg.opacity(0.25))
                                        .frame(width: 3.5, height: 14)
                                }
                            }
                            Spacer(minLength: 4)
                            Text("\(percent)%")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(accentFg))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous).fill(accent))

                    // 2. Task Completion Progress Tile
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Tasks Progress")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(String(format: "%02d", completedCount))
                                .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                                .contentTransition(.numericText())
                            Text("/ \(String(format: "%02d", totalCount))")
                                .font(.system(.callout, design: .rounded).monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.09))
                                Capsule()
                                    .fill(accent)
                                    .frame(width: ratio > 0 ? max(8, geo.size.width * ratio) : 0)
                            }
                        }
                        .frame(height: 7)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )

                    // 3. Completed Count Tile
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Completed")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(String(format: "%02d", completedCount))
                            .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                            .foregroundStyle(.primary)

                        Text(completedCount == 0 ? "None finished yet" : "Shown below")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )
                }

                if tasks.isEmpty && completedTasks.isEmpty {
                    ContentUnavailableView {
                        Label("No tasks here", systemImage: "checkmark.circle")
                    } description: {
                        Text("Click + New Task to add one to this project.")
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    if !tasks.isEmpty {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 280, maximum: 380), spacing: 12)],
                            spacing: 12
                        ) {
                            ForEach(tasks) { task in
                                BentoTaskChip(
                                    task: task,
                                    accentColor: accent,
                                    isSelected: selectedTask?.id == task.id,
                                    onSelect: { selectedTask = task }
                                )
                            }
                        }
                    }

                    if !completedTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("COMPLETED · \(completedTasks.count)")
                                    .font(.caption2.weight(.bold))
                                    .tracking(0.9)
                                    .foregroundStyle(.tertiary)
                                Rectangle()
                                    .fill(ZeroInUI.hairlineBorder)
                                    .frame(height: 1)
                            }
                            .padding(.top, 8)

                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 280, maximum: 380), spacing: 12)],
                                spacing: 12
                            ) {
                                ForEach(completedTasks) { task in
                                    BentoTaskChip(
                                        task: task,
                                        accentColor: accent,
                                        isSelected: selectedTask?.id == task.id,
                                        onSelect: { selectedTask = task }
                                    )
                                    .opacity(0.68)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, timerEngine.activeTask != nil ? 90 : 24)
        }
    }

    // MARK: - Pinned Bottom Now Focusing Pill

    private var breakDockCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(timerEngine.pomodoroPhase.label.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Text("Sprint \(timerEngine.completedSprintsInCycle)/\(timerEngine.sprintsPerCycle)")
                    .font(.caption.weight(.semibold))
            }

            Rectangle()
                .fill(ZeroInUI.hairlineBorder)
                .frame(width: 1, height: 20)

            Text(TimeFormatting.formatClock(timerEngine.breakRemaining))
                .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())

            HStack(spacing: 6) {
                Button("Skip") {
                    timerEngine.skipBreak()
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.08)))

                Button("Resume") {
                    timerEngine.resumeAfterBreak(from: incompleteTasks)
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(ZeroInUI.bentoSurface(for: colorScheme)))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
    }

    private func nowFocusingDock(for activeTask: TaskItem) -> some View {
        let accent = themeManager.accentFill(for: colorScheme)
        let accentFg = themeManager.accentForeground(for: colorScheme)

        return HStack(spacing: 12) {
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

            VStack(alignment: .leading, spacing: 1) {
                Text(timerEngine.activeCount > 1
                     ? "\(timerEngine.activeCount) ACTIVE TIMERS"
                     : (activeTask.project?.name.uppercased() ?? "FOCUSING"))
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(accentFg.opacity(0.70))
                Text(activeTask.title)
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(accentFg)
                    .lineLimit(1)
            }
            .padding(.top, 1.5)
            .onTapGesture {
                selectedTask = activeTask
            }

            Rectangle()
                .fill(accentFg.opacity(0.22))
                .frame(width: 1, height: 20)

            let dockDuration: TimeInterval = {
                if timerEngine.focusMode == .pomodoro {
                    if timerEngine.isRunning(activeTask) {
                        return timerEngine.pomodoroRemaining
                    }
                    let lastElapsed = activeTask.sessions.last?.elapsedDuration(at: timerEngine.currentTime) ?? 0
                    return max(0, timerEngine.pomodoroTotalDuration - lastElapsed)
                }
                return activeTask.totalDuration(at: timerEngine.currentTime)
            }()

            Text(TimeFormatting.formatClock(dockDuration))
            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(accentFg)

            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.pause()
                    }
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
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accentFg)
                    }
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(accentFg.opacity(0.16)))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.toggleCompletion(for: activeTask)
                    }
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(accentFg))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 9)
        .padding(.vertical, 8)
        .background(Capsule().fill(accent))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }
}

// MARK: - Project Bento Tile

private struct ProjectBentoTile: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let project: Project?
    let tasks: [TaskItem]
    let completedCount: Int
    let totalCount: Int
    @Binding var selectedTask: TaskItem?
    let onExpand: () -> Void
    let onAddTask: () -> Void
    let onEditProject: () -> Void

    @State private var isHovered = false

    private var accentColor: Color {
        themeManager.accentColor
    }

    private var totalTracked: TimeInterval {
        let now = timerEngine.currentTime
        return tasks.reduce(0) { $0 + $1.totalDuration(at: timerEngine.isRunning($1) ? now : .now) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Tile Header
            HStack(spacing: 8) {
                Image(systemName: project?.iconName ?? "tray")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(project.map { Color(hex: $0.colorHex) } ?? .secondary)

                Text(project?.name ?? "Unassigned")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .lineLimit(1)

                if project?.isPinned == true {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }

                let tileAccent = project.map { Color(hex: $0.colorHex) } ?? accentColor
                Text("\(tasks.count)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(tileAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tileAccent.opacity(0.14)))

                Spacer()

                if totalTracked > 0 {
                    Text(TimeFormatting.formatCompact(totalTracked))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Button(action: onAddTask) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Add task to \(project?.name ?? "Unassigned")")

                if project != nil {
                    Button(action: onEditProject) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Edit Project")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onExpand)

            if totalCount > 0 {
                let ratio = Double(completedCount) / Double(totalCount)
                let percent = Int((ratio * 100).rounded())

                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.09))
                            Capsule()
                                .fill(accentColor)
                                .frame(width: ratio > 0 ? max(6, geo.size.width * ratio) : 0)
                        }
                    }
                    .frame(height: 5)

                    Text("\(String(format: "%02d", completedCount))/\(String(format: "%02d", totalCount)) · \(percent)%")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText())
                        .foregroundStyle(.secondary)
                }
                .animation(.snappy(duration: 0.22), value: completedCount)
                .animation(.snappy(duration: 0.22), value: totalCount)
            }

            Divider().opacity(0.4)

            if tasks.isEmpty {
                VStack(spacing: 6) {
                    Text("All clear")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Button("Add first task", action: onAddTask)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                VStack(spacing: 7) {
                    ForEach(tasks.prefix(4)) { task in
                        BentoTaskChip(
                            task: task,
                            accentColor: accentColor,
                            isSelected: selectedTask?.id == task.id,
                            onSelect: { selectedTask = task }
                        )
                    }
                }

                if tasks.count > 4 {
                    Button(action: onExpand) {
                        HStack {
                            Text("View all \(tasks.count) tasks")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.top, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(hex: "#161B24").opacity(0.28) : Color.white.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .strokeBorder(isHovered ? accentColor.opacity(0.45) : ZeroInUI.hairlineBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(isHovered ? 0.14 : 0.05), radius: isHovered ? 12 : 4, y: isHovered ? 4 : 3)
        .scaleEffect(isHovered ? 1.015 : 1.0)
        .onHover { hovering in
            withAnimation(ZeroInMotion.fastEaseInCubic) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Interactive Task Chip inside Tile

private struct BentoTaskChip: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let task: TaskItem
    let accentColor: Color
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    private var isRunning: Bool {
        timerEngine.isRunning(task)
    }

    private var trackedTime: TimeInterval {
        task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(task.isCompleted ? Color.primary : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.callout.weight(isRunning ? .semibold : .medium))
                    .lineLimit(1)

                if task.isToday || task.dueDate != nil || task.priority != .none || !task.subtasks.isEmpty {
                    HStack(spacing: 6) {
                        if let symbol = task.priority.symbolName {
                            Image(systemName: symbol)
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(task.priority.tintColor)
                        }
                        if task.isToday {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.primary)
                        }
                        if let dueDate = task.dueDate {
                            Text(dueDate.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.caption2)
                                .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) ? .red : .secondary)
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

            Spacer(minLength: 4)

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
                    .font(.system(size: 9, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle((isRunning || isHovered) ? themeManager.accentForeground(for: colorScheme) : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill((isRunning || isHovered) ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.07))
                    )
            }
            .buttonStyle(TactileButtonStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isRunning ? accentColor.opacity(0.14) : ZeroInUI.cardSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? accentColor.opacity(0.90) : (isRunning ? accentColor.opacity(0.5) : ZeroInUI.hairlineBorder),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .scaleEffect(isHovered && !isSelected ? 1.01 : 1.0)
        .animation(ZeroInMotion.fastEaseInCubic, value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggle(task: task)
                }
            } label: {
                Label(isRunning ? "Pause Timer" : "Start Timer", systemImage: isRunning ? "pause.fill" : "play.fill")
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Label(task.isCompleted ? "Reopen Task" : "Mark Complete", systemImage: task.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }

            Button {
                task.isToday.toggle()
                timerEngine.saveContext()
            } label: {
                Label(task.isToday ? "Remove from Today" : "Add to Today", systemImage: task.isToday ? "star.slash" : "star.fill")
            }

            Divider()

            Button {
                let copy = timerEngine.duplicateTask(task)
                onSelect()
                _ = copy
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.archiveTask(task)
                }
            } label: {
                Label("Move to Archive", systemImage: "archivebox")
            }

            Divider()

            Button(role: .destructive) {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.deleteTask(task)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
