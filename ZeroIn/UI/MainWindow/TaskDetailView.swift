import SwiftData
import SwiftUI

struct TaskDetailView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(\.colorScheme) private var colorScheme

    @Query(
        filter: #Predicate<Project> { !$0.isArchived },
        sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)]
    )
    private var projects: [Project]

    @Bindable var task: TaskItem
    let onDeleted: () -> Void

    @State private var editingSession: TimeSession?
    @State private var isAddingSession = false
    @State private var showDeleteConfirmation = false
    @State private var newSubtaskTitle = ""
    @State private var statusStore = BoardStatusStore.shared
    @State private var isShowingStatusCustomizer = false
    @State private var isGeneratingSubtasks = false

    private var isRunning: Bool {
        timerEngine.isRunning(task)
    }

    private var totalTracked: TimeInterval {
        task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                titleAndTimerSection

                metadataSection
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )

                notesSection
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )

                subtasksSection
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )

                sessionsSection
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .fill(ZeroInUI.bentoSurface(for: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                            .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                    )

                HStack(spacing: 10) {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            _ = timerEngine.duplicateTask(task)
                        }
                    } label: {
                        Label("Duplicate", systemImage: "doc.on.doc")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                    .fill(ZeroInUI.bentoSurface(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showDeleteConfirmation = true
                    } label: {
                        Label("Delete Task", systemImage: "trash")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                    .fill(Color.red.opacity(0.10))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                                    .strokeBorder(Color.red.opacity(0.25), lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
        .sheet(item: $editingSession) { session in
            SessionEditorSheet(session: session)
        }
        .sheet(isPresented: $isAddingSession) {
            SessionEditorSheet(task: task)
        }
        .sheet(isPresented: $isShowingStatusCustomizer) {
            KanbanStatusCustomizerSheet(statusStore: statusStore, allTasks: [task])
        }
        .confirmationDialog(
            "Delete \"\(task.title)\"?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Task", role: .destructive) {
                timerEngine.deleteTask(task)
                onDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will also delete all recorded time sessions for this task.")
        }
    }

    private var titleAndTimerSection: some View {
        let accentColor = Color(hex: task.project?.colorHex ?? ProjectPalette.defaultHex)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                TextField("Task title", text: $task.title, axis: .vertical)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .textFieldStyle(.plain)
                    .onChange(of: task.title) { _, _ in
                        timerEngine.saveContext()
                    }

                Button {
                    onDeleted()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close inspector (Esc)")
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total Tracked")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(TimeFormatting.formatClock(totalTracked))
                        .font(.system(.title2, design: .rounded).monospacedDigit().weight(.bold))
                        .foregroundStyle(isRunning ? accentColor : .primary)
                }

                Spacer()

                Button {
                    timerEngine.toggle(task: task)
                } label: {
                    Label(
                        isRunning ? "Pause" : (task.isCompleted ? "Resume" : "Play"),
                        systemImage: isRunning ? "pause.fill" : "play.fill"
                    )
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.primary))
                }
                .buttonStyle(.plain)

                Button {
                    timerEngine.toggleCompletion(for: task)
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(task.isCompleted ? (colorScheme == .dark ? Color.black : Color.white) : .primary)
                        .frame(width: 32, height: 30)
                        .background(
                            Capsule().fill(
                                task.isCompleted
                                    ? Color.primary
                                    : Color.primary.opacity(0.08)
                            )
                        )
                        .overlay(
                            Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help(task.isCompleted ? "Reopen task" : "Mark complete")
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(isRunning ? 0.16 : 0.08), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .strokeBorder(isRunning ? accentColor.opacity(0.4) : ZeroInUI.hairlineBorder, lineWidth: 1)
            )
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Status")
                    .foregroundStyle(.secondary)
                Spacer()
                let currentStatus = statusStore.resolve(for: task)
                Menu {
                    ForEach(statusStore.orderedStatuses) { status in
                        Button {
                            timerEngine.moveTask(task, to: status)
                        } label: {
                            Label(status.title, systemImage: currentStatus.id == status.id ? "checkmark" : status.symbolName)
                        }
                    }

                    Divider()

                    Button {
                        isShowingStatusCustomizer = true
                    } label: {
                        Label("Customize Statuses...", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    inspectorMenuPill(currentStatus.title, symbol: currentStatus.symbolName)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Divider().opacity(0.3)

            HStack {
                Text("Project")
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button {
                        task.project = nil
                        timerEngine.saveContext()
                    } label: {
                        Label("Unassigned", systemImage: task.project == nil ? "checkmark" : "")
                    }
                    if !projects.isEmpty {
                        Divider()
                        ForEach(projects) { project in
                            Button {
                                task.project = project
                                timerEngine.saveContext()
                            } label: {
                                Label(project.name, systemImage: task.project?.id == project.id ? "checkmark" : "")
                            }
                        }
                    }
                } label: {
                    inspectorMenuPill(task.project?.name ?? "Unassigned", symbol: task.project?.iconName ?? "tray")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Divider().opacity(0.3)

            HStack {
                Text("Priority")
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(TaskPriority.allCases) { level in
                        Button {
                            task.priority = level
                            timerEngine.saveContext()
                        } label: {
                            Label(level.label, systemImage: task.priority == level ? "checkmark" : "")
                        }
                    }
                } label: {
                    inspectorMenuPill(task.priority.label, symbol: task.priority.symbolName, symbolTint: task.priority.tintColor)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Divider().opacity(0.3)

            HStack {
                Text("Estimate")
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button {
                        task.estimatedMinutes = 0
                        timerEngine.saveContext()
                    } label: {
                        Label("Auto", systemImage: task.estimatedMinutes == 0 ? "checkmark" : "")
                    }
                    Divider()
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { mins in
                        Button {
                            task.estimatedMinutes = mins
                            timerEngine.saveContext()
                        } label: {
                            let label = mins >= 60 ? (mins % 60 == 0 ? "\(mins / 60)h" : "\(mins / 60)h \(mins % 60)m") : "\(mins)m"
                            Label(label, systemImage: task.estimatedMinutes == mins ? "checkmark" : "")
                        }
                    }
                } label: {
                    let estLabel: String = {
                        let m = task.estimatedMinutes
                        if m <= 0 { return "Auto" }
                        return m >= 60 ? (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m") : "\(m)m"
                    }()
                    inspectorMenuPill(estLabel, symbol: "clock", symbolTint: .secondary)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Divider().opacity(0.3)

            HStack {
                Text("Focus Today")
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle("", isOn: $task.isToday)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Color.primary.opacity(0.45))
                    .onChange(of: task.isToday) { _, _ in
                        timerEngine.saveContext()
                    }
            }

            Divider().opacity(0.3)

            HStack(spacing: 8) {
                Text("Due Date")
                    .foregroundStyle(.secondary)
                Spacer()
                if task.dueDate != nil {
                    DatePicker(
                        "Due Date",
                        selection: dueDateValueBinding,
                        displayedComponents: [.date]
                    )
                    .labelsHidden()
                    .controlSize(.small)
                }
                Toggle("", isOn: hasDueDateBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Color.primary.opacity(0.45))
            }

            Divider().opacity(0.3)

            AutoTagChipsEditor(
                title: "Auto-Tag",
                keywordString: $task.autoMatchKeyword,
                placeholder: "Add app or window tag...",
                onCommit: { timerEngine.saveContext() }
            )
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextEditor(text: $task.notes)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 88, maxHeight: 160)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                )
                .onChange(of: task.notes) { _, _ in
                    timerEngine.saveContext()
                }
        }
    }

    private var subtasksSection: some View {
        let items = task.sortedSubtasks
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Checklist")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if IntelligenceService.shared.isEnabled {
                    Button {
                        guard !isGeneratingSubtasks else { return }
                        isGeneratingSubtasks = true
                        Task { @MainActor in
                            defer { isGeneratingSubtasks = false }
                            let steps = await IntelligenceService.shared.generateSubtasks(for: task.title, notes: task.notes)
                            var existing = Set(
                                task.subtasks.map {
                                    $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                }
                            )
                            for step in steps {
                                let normalized = step.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                guard !normalized.isEmpty,
                                      !existing.contains(normalized),
                                      !Self.isNearDuplicateSubtask(normalized, existing: existing) else { continue }
                                existing.insert(normalized)
                                _ = timerEngine.addSubtask(title: step, to: task)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isGeneratingSubtasks ? "hourglass" : "sparkles")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(isGeneratingSubtasks ? "Breaking down..." : "AI Breakdown")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(isGeneratingSubtasks)
                    .help("Break task into subtasks with AI")
                }
                if let label = task.subtaskProgressLabel {
                    Text(label)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }

            HStack(spacing: 8) {
                TextField("Add step...", text: $newSubtaskTitle)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .onSubmit {
                        addNewSubtask()
                    }

                if !newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        addNewSubtask()
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.primary))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )

            if !items.isEmpty {
                VStack(spacing: 6) {
                    ForEach(items) { subtask in
                        HStack(spacing: 8) {
                            Button {
                                withAnimation(.snappy(duration: 0.18)) {
                                    timerEngine.toggleSubtask(subtask)
                                }
                            } label: {
                                Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(subtask.isCompleted ? Color.primary : .secondary)
                            }
                            .buttonStyle(.plain)

                            Text(subtask.title)
                                .font(.callout)
                                .strikethrough(subtask.isCompleted)
                                .foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                withAnimation(.snappy(duration: 0.18)) {
                                    timerEngine.deleteSubtask(subtask)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .help("Delete step")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.03))
                        )
                    }
                }
            }
        }
    }

    private func addNewSubtask() {
        if timerEngine.addSubtask(title: newSubtaskTitle, to: task) != nil {
            newSubtaskTitle = ""
        }
    }

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Time Sessions (\(task.sessions.count))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    isAddingSession = true
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if task.sortedSessions.isEmpty {
                Text("No sessions recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(task.sortedSessions) { session in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.startTime.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                if let end = session.endTime {
                                    Text("to \(end.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Running now")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                }
                            }

                            Spacer()

                            let duration = session.elapsedDuration(
                                at: session.isRunning ? timerEngine.currentTime : .now
                            )
                            Text(TimeFormatting.formatClock(duration))
                                .font(.caption.monospacedDigit())

                            if !session.isRunning {
                                Button {
                                    editingSession = session
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .help("Edit session")

                                Button {
                                    timerEngine.deleteSession(session)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .help("Delete session")
                            }
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.secondary.opacity(0.06))
                        )
                    }
                }
            }
        }
    }

    private func inspectorMenuPill(_ title: String, symbol: String? = nil, symbolTint: Color = .secondary) -> some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(symbolTint)
            }
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        .contentShape(Capsule())
    }

    private var statusBinding: Binding<TaskStatus> {
        Binding(
            get: { task.status },
            set: { newStatus in
                timerEngine.moveTask(task, to: newStatus)
            }
        )
    }

    private var projectBinding: Binding<UUID?> {
        Binding(
            get: { task.project?.id },
            set: { newID in
                task.project = projects.first(where: { $0.id == newID })
                timerEngine.saveContext()
            }
        )
    }

    private var priorityBinding: Binding<TaskPriority> {
        Binding(
            get: { task.priority },
            set: { newPriority in
                task.priority = newPriority
                timerEngine.saveContext()
            }
        )
    }

    private var hasDueDateBinding: Binding<Bool> {
        Binding(
            get: { task.dueDate != nil },
            set: { enabled in
                task.dueDate = enabled ? Calendar.current.startOfDay(for: .now) : nil
                timerEngine.saveContext()
            }
        )
    }

    private var dueDateValueBinding: Binding<Date> {
        Binding(
            get: { task.dueDate ?? .now },
            set: { newDate in
                task.dueDate = newDate
                timerEngine.saveContext()
            }
        )
    }

    private static func isNearDuplicateSubtask(_ candidate: String, existing: Set<String>) -> Bool {
        let candidateTokens = Set(
            candidate
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )
        guard !candidateTokens.isEmpty else { return false }

        for item in existing {
            let itemTokens = Set(
                item
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { $0.count >= 3 }
            )
            guard !itemTokens.isEmpty else { continue }
            let overlap = candidateTokens.intersection(itemTokens).count
            let minCount = min(candidateTokens.count, itemTokens.count)
            if minCount > 0 && Double(overlap) / Double(minCount) >= 0.6 {
                return true
            }
        }
        return false
    }
}
