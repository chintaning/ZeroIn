import SwiftUI

struct KanbanBoardView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let tasks: [TaskItem]
    let showProjectBadge: Bool
    let defaultProject: Project?
    let markTodayOnAdd: Bool
    @Binding var selectedTask: TaskItem?

    @State private var statusStore = BoardStatusStore.shared
    @State private var isShowingStatusCustomizer = false

    var body: some View {
        GeometryReader { geometry in
            let statuses = statusStore.orderedStatuses
            let horizontalPadding: CGFloat = 18
            let columnSpacing: CGFloat = 12
            let addColumnWidth: CGFloat = 104
            let availableWidth = max(680, geometry.size.width - horizontalPadding * 2)
            let visibleColumns = max(3, min(statuses.count, 4))
            let widthBudget = availableWidth - addColumnWidth - columnSpacing * CGFloat(visibleColumns)
            let columnWidth = min(272, max(226, widthBudget / CGFloat(visibleColumns)))

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedTask = nil
                    }

                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("\(statuses.count) Statuses")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button {
                            isShowingStatusCustomizer = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Customize Statuses")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 10)
                    .padding(.bottom, 4)

                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(alignment: .top, spacing: columnSpacing) {
                            ForEach(statuses) { status in
                                KanbanColumnView(
                                    status: status,
                                    allStatuses: statuses,
                                    tasks: tasksForStatus(status),
                                    allScopedTasks: tasks,
                                    showProjectBadge: showProjectBadge,
                                    defaultProject: defaultProject,
                                    markTodayOnAdd: markTodayOnAdd,
                                    selectedTask: $selectedTask,
                                    statusStore: statusStore,
                                    onOpenCustomizer: { isShowingStatusCustomizer = true }
                                )
                                .frame(width: columnWidth)
                            }

                            addStatusColumnButton
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 10)
                        .frame(minHeight: max(260, geometry.size.height - 40), alignment: .top)
                    }
                }
            }
        }
        .onKeyPress(.escape) {
            if selectedTask != nil {
                selectedTask = nil
                return .handled
            }
            return .ignored
        }
        .sheet(isPresented: $isShowingStatusCustomizer) {
            KanbanStatusCustomizerSheet(statusStore: statusStore, allTasks: tasks)
        }
    }

    private var addStatusColumnButton: some View {
        Button {
            isShowingStatusCustomizer = true
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Customize\nStatuses")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 112, height: 118)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous)
                    .fill(ZeroInUI.bentoSurface(for: colorScheme).opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .foregroundStyle(ZeroInUI.hairlineBorder)
            )
            .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Add, rename, or reorder Kanban statuses")
    }

    private func tasksForStatus(_ status: BoardStatus) -> [TaskItem] {
        tasks
            .filter { statusStore.matches($0, status: status) }
            .sorted { lhs, rhs in
                if status.isDone {
                    return (lhs.completedAt ?? lhs.createdAt) > (rhs.completedAt ?? rhs.createdAt)
                }
                let lRunning = timerEngine.isRunning(lhs)
                let rRunning = timerEngine.isRunning(rhs)
                if lRunning != rRunning { return lRunning }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
    }
}

private struct KanbanColumnView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(\.colorScheme) private var colorScheme

    let status: BoardStatus
    let allStatuses: [BoardStatus]
    let tasks: [TaskItem]
    let allScopedTasks: [TaskItem]
    let showProjectBadge: Bool
    let defaultProject: Project?
    let markTodayOnAdd: Bool
    @Binding var selectedTask: TaskItem?
    let statusStore: BoardStatusStore
    let onOpenCustomizer: () -> Void

    @State private var isDropTargeted = false
    @State private var isAddingInline = false
    @State private var inlineTitle = ""
    @FocusState private var isInlineFieldFocused: Bool

    private var columnAccent: Color {
        if let builtIn = status.builtInStatus {
            return ZeroInUI.columnAccent(for: builtIn)
        }
        return Color.primary.opacity(0.75)
    }

    private var columnTotalTime: TimeInterval {
        let now = timerEngine.currentTime
        return tasks.reduce(0) { sum, task in
            sum + task.totalDuration(at: timerEngine.isRunning(task) ? now : .now)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(columnAccent)
                .frame(height: 2.5)
                .padding(.horizontal, 4)

            columnHeader
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedTask = nil
                }

            if isAddingInline {
                inlineAddCard
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 9) {
                    if tasks.isEmpty && !isAddingInline {
                        emptyColumnPlaceholder
                            .onTapGesture {
                                selectedTask = nil
                            }
                    } else {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                            KanbanCardView(
                                task: task,
                                showProjectBadge: showProjectBadge,
                                isSelected: selectedTask?.id == task.id
                            )
                            .onTapGesture {
                                selectedTask = task
                            }
                            .draggable(task.id.uuidString) {
                                KanbanDragPreview(task: task)
                            }
                            .dropDestination(for: String.self) { items, _ in
                                handleDrop(items: items, insertAt: index)
                            }
                            .contextMenu {
                                cardContextMenu(for: task)
                            }
                        }
                    }
                }
                .animation(ZeroInMotion.easeInCubic, value: tasks.map(\.id))
                .padding(.horizontal, 6)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, minHeight: 160, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedTask = nil
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous)
                .fill(ZeroInUI.columnSurface(for: colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous)
                        .fill(isDropTargeted ? columnAccent.opacity(0.08) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.columnCornerRadius, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? columnAccent.opacity(0.65) : ZeroInUI.hairlineBorder,
                    lineWidth: isDropTargeted ? 1.5 : 1
                )
        )
        .scaleEffect(isDropTargeted ? 1.012 : 1.0)
        .animation(ZeroInMotion.fastEaseInCubic, value: isDropTargeted)
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items: items)
        } isTargeted: { targeted in
            if isDropTargeted != targeted {
                withAnimation(.easeInOut(duration: 0.14)) {
                    isDropTargeted = targeted
                }
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 7) {
            Image(systemName: status.symbolName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(columnAccent)

            Text(status.title)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .lineLimit(1)

            Text("\(tasks.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .contentTransition(.numericText())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .animation(.snappy(duration: 0.18), value: tasks.count)

            Spacer(minLength: 4)

            if columnTotalTime > 0 {
                Text(TimeFormatting.formatCompact(columnTotalTime))
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if !status.isDone {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        isAddingInline.toggle()
                        isInlineFieldFocused = isAddingInline
                    }
                } label: {
                    Image(systemName: isAddingInline ? "xmark" : "plus")
                        .font(.caption.weight(.bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Add task to \(status.title)")
            }

            Menu {
                Button {
                    onOpenCustomizer()
                } label: {
                    Label("Customize Statuses...", systemImage: "slider.horizontal.3")
                }

                Divider()

                Button {
                    statusStore.moveStatus(id: status.id, direction: -1)
                } label: {
                    Label("Move Column Left", systemImage: "arrow.left")
                }
                .disabled(allStatuses.first?.id == status.id)

                Button {
                    statusStore.moveStatus(id: status.id, direction: 1)
                } label: {
                    Label("Move Column Right", systemImage: "arrow.right")
                }
                .disabled(allStatuses.last?.id == status.id)

                if !status.isBuiltIn {
                    Divider()
                    Button(role: .destructive) {
                        statusStore.deleteStatus(id: status.id, migratingTasksIn: allScopedTasks)
                        timerEngine.saveContext()
                    } label: {
                        Label("Delete Status", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.04)))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 4)
    }

    private var inlineAddCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Task title (optional #Project)...", text: $inlineTitle)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($isInlineFieldFocused)
                .onSubmit(submitInlineTask)

            HStack {
                Spacer()
                Button("Cancel") {
                    inlineTitle = ""
                    isAddingInline = false
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Add") {
                    submitInlineTask()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(inlineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.elevatedCardBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(columnAccent.opacity(0.5), lineWidth: 1)
        )
    }

    private var emptyColumnPlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: status.isDone ? "checkmark.seal" : "tray")
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(emptyMessage)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                .foregroundStyle(isDropTargeted ? columnAccent.opacity(0.45) : Color.primary.opacity(0.08))
        )
    }

    private var emptyMessage: String {
        if status.isDone { return "Completed cards appear here" }
        if status.builtInStatus == .todo { return "Drop tasks here or click + to add" }
        if status.builtInStatus == .inProgress { return "Press Play or drag a card here" }
        return "Drop tasks here or click + to add"
    }

    private func submitInlineTask() {
        let initialBuiltIn = status.builtInStatus ?? .inProgress
        let created = timerEngine.createTask(
            rawInput: inlineTitle,
            defaultProject: defaultProject,
            markToday: markTodayOnAdd,
            status: initialBuiltIn,
            startImmediately: false
        )
        if let created {
            if !status.isBuiltIn {
                created.customStatusID = status.id
                timerEngine.saveContext()
            }
            inlineTitle = ""
            isAddingInline = false
            selectedTask = created
        }
    }

    private func handleDrop(items: [String], insertAt targetIndex: Int? = nil) -> Bool {
        var movedAny = false
        withAnimation(.snappy(duration: 0.22)) {
            for rawID in items {
                guard let uuid = UUID(uuidString: rawID),
                      let task = allScopedTasks.first(where: { $0.id == uuid }) else {
                    continue
                }
                if targetIndex != nil || !statusStore.matches(task, status: status) {
                    timerEngine.moveTask(task, to: status, insertAt: targetIndex, within: tasks)
                }
                movedAny = true
            }
        }
        return movedAny
    }

    @ViewBuilder
    private func cardContextMenu(for task: TaskItem) -> some View {
        Button {
            timerEngine.toggle(task: task)
        } label: {
            Label(
                timerEngine.isRunning(task) ? "Pause Timer" : "Start Timer",
                systemImage: timerEngine.isRunning(task) ? "pause.fill" : "play.fill"
            )
        }

        Menu("Move to") {
            ForEach(allStatuses) { target in
                if !statusStore.matches(task, status: target) {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            timerEngine.moveTask(task, to: target)
                        }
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

private struct KanbanDragPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    let task: TaskItem

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.primary.opacity(0.65))
                .frame(width: 7, height: 7)
            Text(task.title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ZeroInUI.cardSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.45), lineWidth: 1)
        )
        .frame(width: 220)
    }
}

private struct KanbanCardView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let task: TaskItem
    let showProjectBadge: Bool
    let isSelected: Bool

    @State private var isHovered = false

    private var isRunning: Bool {
        timerEngine.isRunning(task)
    }

    private var trackedTime: TimeInterval {
        task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
    }

    private var accentColor: Color {
        ZeroInUI.columnAccent(for: task.status)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if (showProjectBadge && task.project != nil) || task.priority != .none {
                HStack(spacing: 6) {
                    if showProjectBadge, let project = task.project {
                        ProjectBadge(project: project)
                    }

                    if let symbol = task.priority.symbolName {
                        HStack(spacing: 3) {
                            Image(systemName: symbol)
                                .font(.system(size: 9, weight: .bold))
                            Text(task.priority.label)
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(task.priority.tintColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(task.priority.tintColor.opacity(0.14)))
                    }

                    Spacer(minLength: 0)
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.toggleCompletion(for: task)
                    }
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(task.isCompleted ? Color.primary : .secondary)
                        .padding(.top, 1)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .strikethrough(task.isCompleted)
                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    let notesPreview = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !notesPreview.isEmpty {
                        Text(notesPreview)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }

            HStack(spacing: 6) {
                if trackedTime > 0 || isRunning {
                    HStack(spacing: 4) {
                        Image(systemName: isRunning ? "waveform" : "clock")
                            .font(.system(size: 10))
                            .contentTransition(.symbolEffect(.replace))
                        Text(isRunning ? TimeFormatting.formatClock(trackedTime) : TimeFormatting.formatCompact(trackedTime))
                            .font(.caption.monospacedDigit().weight(isRunning ? .semibold : .medium))
                            .contentTransition(.numericText())
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isRunning ? .primary : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isRunning ? Color.primary.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                }

                if let subProgress = task.subtaskProgressLabel {
                    HStack(spacing: 3) {
                        Image(systemName: "checklist")
                            .font(.system(size: 9))
                        Text(subProgress)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }

                if task.isToday {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.primary)
                }

                if let dueDate = task.dueDate {
                    HStack(spacing: 3) {
                        Image(systemName: "calendar")
                            .font(.system(size: 9))
                        Text(dueDate.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) && !task.isCompleted ? .red : .secondary)
                }

                Spacer(minLength: 4)

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.toggle(task: task)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        if isRunning {
                            Text("Pause")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isRunning || isHovered ? themeManager.accentForeground(for: colorScheme) : .secondary)
                    .padding(.horizontal, isRunning ? 9 : 8)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(isRunning || isHovered ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.07))
                    )
                }
                .buttonStyle(.plain)
                .help(isRunning ? "Pause timer" : "Start timer")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.cardSurface(for: colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                        .fill(isRunning ? Color.primary.opacity(0.08) : Color.clear)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.primary.opacity(0.85)
                        : (isRunning ? Color.primary.opacity(0.45) : (isHovered ? Color.primary.opacity(0.22) : ZeroInUI.hairlineBorder)),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .scaleEffect(isHovered && !isSelected ? 1.014 : 1.0)
        .shadow(
            color: .black.opacity(isHovered || isSelected ? 0.12 : 0.04),
            radius: isHovered || isRunning ? 8 : 2,
            y: 3
        )
        .animation(.snappy(duration: 0.2), value: isRunning)
        .animation(.snappy(duration: 0.18), value: task.isCompleted)
        .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(ZeroInMotion.fastEaseInCubic) {
                isHovered = hovering
            }
        }
    }
}

struct KanbanStatusCustomizerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let statusStore: BoardStatusStore
    let allTasks: [TaskItem]

    @State private var newStatusTitle = ""
    @State private var newStatusSymbol = "clock.circle.fill"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Customize Statuses")
                        .font(.system(.headline, design: .rounded).weight(.bold))
                    Text("Add, rename, reorder, or customize board columns and task statuses.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            // Add new status row
            HStack(spacing: 8) {
                StatusSymbolPickerButton(
                    selectedSymbol: newStatusSymbol,
                    isRoundedRect: true,
                    onSelect: { newStatusSymbol = $0 }
                )

                TextField("New status name (e.g. In Review, Blocked)...", text: $newStatusTitle)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    .onSubmit(addNewStatus)

                Button {
                    addNewStatus()
                } label: {
                    Text("Add")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
                .disabled(newStatusTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ScrollView {
                VStack(spacing: 6) {
                    let ordered = statusStore.orderedStatuses
                    ForEach(ordered) { item in
                        HStack(spacing: 8) {
                            StatusSymbolPickerButton(
                                selectedSymbol: item.symbolName,
                                isRoundedRect: false,
                                onSelect: { statusStore.updateStatus(id: item.id, symbolName: $0) }
                            )

                            TextField(
                                "Status name",
                                text: Binding(
                                    get: { item.title },
                                    set: { statusStore.updateStatus(id: item.id, title: $0) }
                                )
                            )
                            .textFieldStyle(.plain)
                            .font(.callout.weight(.medium))

                            if item.isBuiltIn {
                                Text("Default")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.05)))
                            }

                            Button {
                                statusStore.moveStatus(id: item.id, direction: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .disabled(ordered.first?.id == item.id)

                            Button {
                                statusStore.moveStatus(id: item.id, direction: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .disabled(ordered.last?.id == item.id)

                            if !item.isBuiltIn {
                                Button(role: .destructive) {
                                    statusStore.deleteStatus(id: item.id, migratingTasksIn: allTasks)
                                    timerEngine.saveContext()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red.opacity(0.85))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                    }
                }
            }
            .frame(maxHeight: 260)

            HStack {
                Button("Reset to Defaults") {
                    statusStore.resetToDefaults(migratingTasksIn: allTasks)
                    timerEngine.saveContext()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(ZeroInUI.canvasBackground(for: colorScheme))
    }

    private func addNewStatus() {
        if statusStore.addStatus(title: newStatusTitle, symbolName: newStatusSymbol) != nil {
            newStatusTitle = ""
        }
    }
}

private struct StatusSymbolPickerButton: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let selectedSymbol: String
    let isRoundedRect: Bool
    let onSelect: (String) -> Void

    @State private var isPresented = false
    @State private var customSymbolInput = ""
    @State private var symbols: [String] = BoardStatus.allSymbolOptions

    private let columns = Array(repeating: GridItem(.fixed(32), spacing: 6), count: 5)

    var body: some View {
        Button {
            symbols = BoardStatus.allSymbolOptions
            isPresented.toggle()
        } label: {
            Image(systemName: selectedSymbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: isRoundedRect ? 30 : 26, height: isRoundedRect ? 28 : 26)
                .background(
                    Group {
                        if isRoundedRect {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(ZeroInUI.cardSurface(for: colorScheme))
                        } else {
                            Circle()
                                .fill(Color.primary.opacity(0.06))
                        }
                    }
                )
                .overlay(
                    Group {
                        if isRoundedRect {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        }
                    }
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(symbols, id: \.self) { symbol in
                        let isSelected = symbol == selectedSymbol
                        Button {
                            onSelect(symbol)
                            isPresented = false
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isSelected ? themeManager.accentForeground(for: colorScheme) : .primary)
                                .frame(width: 32, height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.06))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 6) {
                    TextField("SF Symbol...", text: $customSymbolInput)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                        .onSubmit(addCustomSymbol)

                    Button("Add") {
                        addCustomSymbol()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
            }
            .padding(10)
            .frame(width: 210)
        }
    }

    private func addCustomSymbol() {
        guard let added = BoardStatus.addCustomSymbol(customSymbolInput) else { return }
        symbols = BoardStatus.allSymbolOptions
        onSelect(added)
        customSymbolInput = ""
        isPresented = false
    }
}
