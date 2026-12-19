import SwiftUI

struct KanbanBoardView: View {
    @Environment(TimerEngine.self) private var timerEngine

    let tasks: [TaskItem]
    let showProjectBadge: Bool
    let defaultProject: Project?
    let markTodayOnAdd: Bool
    @Binding var selectedTask: TaskItem?

    var body: some View {
        GeometryReader { geometry in
            let horizontalPadding: CGFloat = 18
            let columnSpacing: CGFloat = 16
            let availableWidth = max(780, geometry.size.width - horizontalPadding * 2)
            let columnWidth = max(255, (availableWidth - columnSpacing * 2) / 3)

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedTask = nil
                    }

                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: columnSpacing) {
                        ForEach(TaskStatus.allCases) { status in
                            KanbanColumnView(
                                status: status,
                                tasks: tasksForStatus(status),
                                allScopedTasks: tasks,
                                showProjectBadge: showProjectBadge,
                                defaultProject: defaultProject,
                                markTodayOnAdd: markTodayOnAdd,
                                selectedTask: $selectedTask
                            )
                            .frame(width: columnWidth)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 16)
                    .frame(minHeight: geometry.size.height, alignment: .top)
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
    }

    private func tasksForStatus(_ status: TaskStatus) -> [TaskItem] {
        tasks
            .filter { $0.status == status }
            .sorted { lhs, rhs in
                if status == .done {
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

    let status: TaskStatus
    let tasks: [TaskItem]
    let allScopedTasks: [TaskItem]
    let showProjectBadge: Bool
    let defaultProject: Project?
    let markTodayOnAdd: Bool
    @Binding var selectedTask: TaskItem?

    @State private var isDropTargeted = false
    @State private var isAddingInline = false
    @State private var inlineTitle = ""
    @FocusState private var isInlineFieldFocused: Bool

    private var columnAccent: Color {
        ZeroInUI.columnAccent(for: status)
    }

    private var columnTotalTime: TimeInterval {
        let now = timerEngine.currentTime
        return tasks.reduce(0) { sum, task in
            sum + task.totalDuration(at: timerEngine.isRunning(task) ? now : .now)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Subtle top accent bar
            Capsule()
                .fill(columnAccent.gradient)
                .frame(height: 3)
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
                .animation(.snappy(duration: 0.22), value: tasks.map(\.id))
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
        HStack(spacing: 8) {
            Image(systemName: status.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(columnAccent)

            Text(status.title)
                .font(.system(.subheadline, design: .rounded).weight(.bold))

            Text("\(tasks.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .contentTransition(.numericText())
                .foregroundStyle(columnAccent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(columnAccent.opacity(0.14))
                )
                .animation(.snappy(duration: 0.18), value: tasks.count)

            Spacer()

            if columnTotalTime > 0 {
                Text(TimeFormatting.formatCompact(columnTotalTime))
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if status != .done {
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
            Image(systemName: status == .done ? "checkmark.seal" : "tray")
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
        switch status {
        case .todo: return "Drop tasks here or click + to add"
        case .inProgress: return "Press Play or drag a card here"
        case .done: return "Completed cards appear here"
        }
    }

    private func submitInlineTask() {
        let created = timerEngine.createTask(
            rawInput: inlineTitle,
            defaultProject: defaultProject,
            markToday: markTodayOnAdd,
            status: status,
            startImmediately: false
        )
        if let created {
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
                if targetIndex != nil || task.status != status {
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
            ForEach(TaskStatus.allCases) { target in
                if target != task.status {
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
                .fill(Color(hex: task.project?.colorHex ?? ProjectPalette.defaultHex))
                .frame(width: 8, height: 8)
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
                .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1)
        )
        .frame(width: 220)
    }
}

private struct KanbanCardView: View {
    @Environment(TimerEngine.self) private var timerEngine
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
        if let project = task.project {
            return Color(hex: project.colorHex)
        }
        return ZeroInUI.columnAccent(for: task.status)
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
                            .foregroundStyle(task.isCompleted ? Color(hex: "#10B981") : .secondary)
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
                        .foregroundStyle(isRunning ? accentColor : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(isRunning ? accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                    }

                    if task.isToday {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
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
                        .foregroundStyle(isRunning ? .white : (isHovered ? .white : .secondary))
                        .padding(.horizontal, isRunning ? 9 : 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isRunning ? accentColor : (isHovered ? accentColor : Color.primary.opacity(0.07)))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(isRunning ? "Pause timer" : "Start timer")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .padding(.leading, 3.5)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(accentColor)

                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(ZeroInUI.cardSurface(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .fill(isRunning ? accentColor.opacity(0.14) : Color.clear)
                    )
                    .padding(.leading, 3.5)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? accentColor.opacity(0.90)
                        : (isRunning ? accentColor.opacity(0.55) : (isHovered ? Color.primary.opacity(0.22) : ZeroInUI.hairlineBorder)),
                    lineWidth: isSelected ? 1.75 : 1
                )
        )
        .scaleEffect(isHovered && !isSelected ? 1.008 : 1.0)
        .shadow(
            color: isRunning ? accentColor.opacity(0.16) : .black.opacity(isHovered || isSelected ? 0.10 : 0.04),
            radius: isHovered || isRunning ? 6 : 2,
            y: 2
        )
        .animation(.snappy(duration: 0.2), value: isRunning)
        .animation(.snappy(duration: 0.18), value: task.isCompleted)
        .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
