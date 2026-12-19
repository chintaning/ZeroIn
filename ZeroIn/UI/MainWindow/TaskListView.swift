import SwiftData
import SwiftUI

enum TaskStatusFilter: String, CaseIterable, Identifiable {
    case active = "Active"
    case completed = "Completed"
    case all = "All"

    var id: String { rawValue }
}

enum TaskDisplayMode: String, CaseIterable, Identifiable {
    case board = "Board"
    case list = "List"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .board: return "rectangle.3.group"
        case .list: return "list.bullet"
        }
    }
}

enum TaskListScope: Equatable {
    case today
    case allTasks
    case project(Project)
}

struct TaskListView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)])
    private var allTasks: [TaskItem]

    @AppStorage("zeroin.taskDisplayMode") private var displayModeRaw: String = TaskDisplayMode.board.rawValue

    let scope: TaskListScope
    @Binding var selectedTask: TaskItem?
    var onToggleSidebar: () -> Void = {}

    @State private var statusFilter: TaskStatusFilter = .active
    @State private var searchText = ""
    @State private var editingProject: Project?
    @State private var isShowingNewTaskSheet = false

    private var displayMode: TaskDisplayMode {
        TaskDisplayMode(rawValue: displayModeRaw) ?? .board
    }

    private var baseScopedTasks: [TaskItem] {
        let activeTasks = allTasks.filter { !$0.isArchived }
        let base: [TaskItem]
        switch scope {
        case .today:
            base = activeTasks.filter { $0.isIncludedInToday }
        case .allTasks:
            base = activeTasks
        case .project(let project):
            base = activeTasks.filter { $0.project?.id == project.id }
        }

        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.notes.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var listFilteredTasks: [TaskItem] {
        switch statusFilter {
        case .active:
            return baseScopedTasks.filter { !$0.isCompleted }
        case .completed:
            return baseScopedTasks.filter { $0.isCompleted }
        case .all:
            return baseScopedTasks
        }
    }

    private var canReorder: Bool {
        statusFilter == .active && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var headerTitle: String {
        switch scope {
        case .today: return "Today"
        case .allTasks: return "All Tasks"
        case .project(let project): return project.name
        }
    }

    private var currentProject: Project? {
        if case .project(let project) = scope { return project }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            customTopBar
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedTask = nil
                }

            if case .project(let project) = scope {
                projectHeader(for: project)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedTask = nil
                    }
            }

            if displayMode == .list {
                listFilterBar
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedTask = nil
                    }
            }

            Divider()
                .opacity(0.45)

            Group {
                if displayMode == .board {
                    KanbanBoardView(
                        tasks: baseScopedTasks,
                        showProjectBadge: !isProjectScope,
                        defaultProject: currentProject,
                        markTodayOnAdd: scope == .today,
                        selectedTask: $selectedTask
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.992)))
                } else if listFilteredTasks.isEmpty {
                    emptyState
                        .transition(.opacity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(listFilteredTasks) { task in
                                TaskRowView(
                                    task: task,
                                    showProjectBadge: !isProjectScope,
                                    isCompact: false,
                                    isSelected: selectedTask?.id == task.id
                                )
                                .onTapGesture {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        selectedTask = task
                                    }
                                }
                                .contextMenu {
                                    taskContextMenu(for: task)
                                }
                            }
                        }
                        .animation(.snappy(duration: 0.2), value: listFilteredTasks.map(\.id))
                        .padding(.leading, 18)
                        .padding(.trailing, 22)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.992)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedTask = nil
                    }
                }
            }
            .animation(.snappy(duration: 0.22), value: displayMode)
            .animation(.snappy(duration: 0.18), value: statusFilter)
        }
        .sheet(item: $editingProject) { project in
            ProjectSheetView(project: project)
        }
        .sheet(isPresented: $isShowingNewTaskSheet) {
            NewTaskSheetView(
                defaultProject: currentProject,
                defaultToday: scope == .today
            ) { created in
                selectedTask = created
            }
        }
    }

    private var customTopBar: some View {
        HStack(spacing: 12) {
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

            Text(headerTitle)
                .font(.system(.title2, design: .rounded).weight(.bold))

            if let activeTask = timerEngine.activeTask {
                let color = Color(hex: activeTask.project?.colorHex ?? themeManager.accentHex)
                HStack(spacing: 7) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                    Text(activeTask.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 140)
                    Text(TimeFormatting.formatClock(timerEngine.activeTaskCumulativeElapsed))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(color)
                    Button {
                        timerEngine.pause()
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .help("Pause active timer")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 1))
            }

            Spacer(minLength: 8)

            // Solid Search Pill
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Filter tasks...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .frame(width: 140)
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

            // Global + New Task Button
            Button {
                isShowingNewTaskSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color(hex: "#111827") : .white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(colorScheme == .dark ? Color.white : Color(hex: "#111827")))
            }
            .buttonStyle(.plain)
            .help("New Task")

            // Solid Board / List Toggle Pill
            HStack(spacing: 2) {
                ForEach(TaskDisplayMode.allCases) { mode in
                    let isSelected = displayMode == mode
                    let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
                    let selectedFG: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            displayModeRaw = mode.rawValue
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                            Text(mode.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSelected ? selectedFG : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(isSelected ? pillFill : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var isProjectScope: Bool {
        if case .project = scope { return true }
        return false
    }

    @ViewBuilder
    private func projectHeader(for project: Project) -> some View {
        let totalTasks = project.tasks.count
        let completedCount = project.completedTasks.count
        let inProgressCount = project.tasks.filter { $0.status == .inProgress }.count
        let isProjectActive = timerEngine.activeTask?.project?.id == project.id
        let totalTime = project.totalTrackedTime(at: isProjectActive ? timerEngine.currentTime : .now)
        let pct = Int((project.completionProgress * 100).rounded())

        HStack(spacing: 12) {
            // Hero Gradient Bento Card
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .fill(themeManager.accentHeroGradient)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: project.colorHex))
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(.white.opacity(0.65), lineWidth: 1.5))

                        Text(project.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))

                        if project.isArchived {
                            Text("Archived")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(.white.opacity(0.22)))
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }

                    Text(TimeFormatting.formatClock(totalTime))
                        .font(.system(size: 30, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)

                    HStack(spacing: 10) {
                        SegmentedProgressTicks(progress: project.completionProgress, count: 22)
                        Text("\(pct)%")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(themeManager.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.white))
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 280, maxWidth: .infinity)

            // Completion Bento Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Completed", systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit") {
                        editingProject = project
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(themeManager.accentColor)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%02d", completedCount))
                        .font(.system(size: 30, weight: .light, design: .rounded).monospacedDigit())
                    Text("/ \(String(format: "%02d", totalTasks))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                ProgressView(value: project.completionProgress)
                    .tint(themeManager.accentColor)
            }
            .padding(14)
            .frame(width: 190, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .fill(ZeroInUI.bentoSurface(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )

            // Active / Actions Bento Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("In Progress", systemImage: "bolt.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                Text(String(format: "%02d", inProgressCount))
                    .font(.system(size: 30, weight: .light, design: .rounded).monospacedDigit())

                Button(project.isArchived ? "Unarchive" : "Archive") {
                    project.isArchived.toggle()
                    timerEngine.saveContext()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .padding(14)
            .frame(width: 165, alignment: .leading)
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
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var listFilterBar: some View {
        HStack {
            HStack(spacing: 2) {
                ForEach(TaskStatusFilter.allCases) { filter in
                    let isSelected = statusFilter == filter
                    let pillFill: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
                    let selectedFG: Color = colorScheme == .dark ? Color(hex: "#111827") : .white

                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            statusFilter = filter
                        }
                    } label: {
                        Text(filter.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? selectedFG : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(isSelected ? pillFill : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))

            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: "checklist")
        } description: {
            Text(emptyDescription)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        switch statusFilter {
        case .active: return "No active tasks"
        case .completed: return "No completed tasks"
        case .all: return "No tasks yet"
        }
    }

    private var emptyDescription: String {
        if !searchText.isEmpty {
            return "Try clearing your search filter."
        }
        return "Click + in the top bar to add a task."
    }

    private func moveTasks(from source: IndexSet, to destination: Int) {
        var reordered = listFilteredTasks
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, task) in reordered.enumerated() {
            task.sortOrder = index
        }
        timerEngine.saveContext()
    }

    @ViewBuilder
    private func taskContextMenu(for task: TaskItem) -> some View {
        Button {
            timerEngine.toggle(task: task)
        } label: {
            Label(
                timerEngine.isRunning(task) ? "Pause Timer" : "Start Timer",
                systemImage: timerEngine.isRunning(task) ? "pause.fill" : "play.fill"
            )
        }

        Menu("Move to") {
            ForEach(TaskStatus.allCases) { target in
                if target != task.status {
                    Button {
                        timerEngine.moveTask(task, to: target)
                    } label: {
                        Label(target.title, systemImage: target.symbolName)
                    }
                }
            }
        }

        Button {
            task.isToday.toggle()
            timerEngine.saveContext()
        } label: {
            Label(
                task.isToday ? "Remove from Today" : "Focus Today",
                systemImage: task.isToday ? "star.slash" : "star.fill"
            )
        }

        Button {
            withAnimation(.snappy(duration: 0.22)) {
                let copy = timerEngine.duplicateTask(task)
                selectedTask = copy
            }
        } label: {
            Label("Duplicate", systemImage: "doc.on.doc")
        }

        Divider()

        Button(role: .destructive) {
            if selectedTask?.id == task.id {
                selectedTask = nil
            }
            timerEngine.deleteTask(task)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}
