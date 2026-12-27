import SwiftUI

struct FocusQueueView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let tasks: [TaskItem]
    let showProjectBadge: Bool
    let emptyTitle: String
    let emptySubtitle: String
    let onNewTask: () -> Void
    @Binding var selectedTask: TaskItem?

    @State private var statusStore = BoardStatusStore.shared
    @State private var showCompleted = false
    @State private var hoveredTaskID: UUID?

    private var incompleteQueue: [TaskItem] {
        tasks
            .filter { !$0.isCompleted }
            .sorted { lhs, rhs in
                let lRunning = timerEngine.isRunning(lhs)
                let rRunning = timerEngine.isRunning(rhs)
                if lRunning != rRunning { return lRunning }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.priority.rawValue != rhs.priority.rawValue { return lhs.priority.rawValue > rhs.priority.rawValue }
                return lhs.createdAt < rhs.createdAt
            }
    }

    private var completedTasks: [TaskItem] {
        tasks
            .filter(\.isCompleted)
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    private var nowTasks: [TaskItem] {
        let running = incompleteQueue.filter { timerEngine.isRunning($0) }
        if !running.isEmpty { return running }
        return incompleteQueue.first.map { [$0] } ?? []
    }

    private var nextTasks: [TaskItem] {
        let nowIDs = Set(nowTasks.map(\.id))
        return incompleteQueue.filter { !nowIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if incompleteQueue.isEmpty && completedTasks.isEmpty {
                    emptyState
                } else {
                    if !nowTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionHeader(
                                title: timerEngine.activeTask != nil ? "NOW FOCUSING" : "UP NEXT",
                                count: nowTasks.count
                            )

                            ForEach(nowTasks) { task in
                                nowHeroCard(task)
                            }
                        }
                    }

                    if !nextTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                sectionHeader(title: "QUEUE", count: nextTasks.count)
                                Spacer()
                                if IntelligenceService.shared.isEnabled && nextTasks.count > 1 {
                                    Button {
                                        let ranked = IntelligenceService.shared.rankFocusQueue(nextTasks)
                                        withAnimation(.snappy(duration: 0.22)) {
                                            for (idx, item) in ranked.enumerated() {
                                                item.sortOrder = idx
                                            }
                                            timerEngine.saveContext()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "sparkles")
                                                .font(.system(size: 10, weight: .semibold))
                                            Text("Smart Order")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                    .buttonStyle(TactileButtonStyle())
                                    .help("Rank queue by urgency, priority, and momentum")
                                }
                            }

                            LazyVStack(spacing: 6) {
                                ForEach(Array(nextTasks.enumerated()), id: \.element.id) { index, task in
                                    queueRow(task, position: index + 1)
                                }
                            }
                            .animation(ZeroInMotion.easeInCubic, value: nextTasks.map(\.id))
                        }
                    }

                    if !completedTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    showCompleted.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: showCompleted ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                    sectionHeader(title: "COMPLETED", count: completedTasks.count)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if showCompleted {
                                LazyVStack(spacing: 5) {
                                    ForEach(completedTasks) { task in
                                        completedRow(task)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .padding(.bottom, timerEngine.activeTask != nil ? 76 : 16)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
    }

    private func nowHeroCard(_ task: TaskItem) -> some View {
        let isRunning = timerEngine.isRunning(task)
        let isSelected = selectedTask?.id == task.id
        let tracked = task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
        let resolvedStatus = statusStore.resolve(for: task)

        return HStack(spacing: 14) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if showProjectBadge, let project = task.project {
                        ProjectBadge(project: project)
                    }

                    HStack(spacing: 4) {
                        Image(systemName: resolvedStatus.symbolName)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(resolvedStatus.title)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))

                    if let symbol = task.priority.symbolName {
                        HStack(spacing: 3) {
                            Image(systemName: symbol)
                                .font(.system(size: 8.5, weight: .bold))
                            Text(task.priority.label)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(task.priority.tintColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(task.priority.tintColor.opacity(0.14)))
                    }
                }

                Text(task.title)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                let notesPreview = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !notesPreview.isEmpty {
                    Text(notesPreview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                if tracked > 0 || isRunning {
                    Text(isRunning ? TimeFormatting.formatClock(tracked) : TimeFormatting.formatCompact(tracked))
                        .font(.system(.headline, design: .rounded).monospacedDigit().weight(.bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                }

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.toggle(task: task)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(isRunning ? "Pause" : "Focus Now")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .fill(isRunning ? Color.primary.opacity(0.08) : ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                .strokeBorder(isSelected ? Color.primary.opacity(0.75) : (isRunning ? Color.primary.opacity(0.45) : ZeroInUI.hairlineBorder), lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous))
        .tactileInteractive(hoverScale: 1.01)
        .onTapGesture {
            selectedTask = task
        }
        .contextMenu {
            taskContextMenu(for: task, canPromote: false)
        }
    }

    private func queueRow(_ task: TaskItem, position: Int) -> some View {
        let isSelected = selectedTask?.id == task.id
        let isHovered = hoveredTaskID == task.id
        let tracked = task.totalDuration(at: .now)
        let resolvedStatus = statusStore.resolve(for: task)

        return HStack(spacing: 10) {
            Text("\(position)")
                .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 18)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if showProjectBadge, let project = task.project {
                        Text(project.name)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 3) {
                        Image(systemName: resolvedStatus.symbolName)
                            .font(.system(size: 8.5))
                        Text(resolvedStatus.title)
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(.tertiary)

                    if let symbol = task.priority.symbolName {
                        Image(systemName: symbol)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(task.priority.tintColor)
                    }
                    if task.isToday {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.primary.opacity(0.8))
                    }
                }
            }

            Spacer(minLength: 8)

            if tracked > 0 {
                Text(TimeFormatting.formatCompact(tracked))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            if isHovered {
                Button {
                    promoteToTop(task)
                } label: {
                    Image(systemName: "arrow.up.to.line")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("Move to top of queue")
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggle(task: task)
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isHovered ? themeManager.accentForeground(for: colorScheme) : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(isHovered ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help("Start timer")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.065) : ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isSelected ? Color.primary.opacity(0.65) : (isHovered ? Color.primary.opacity(0.20) : ZeroInUI.hairlineBorder), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .scaleEffect(isHovered && !isSelected ? 1.01 : 1.0)
        .animation(ZeroInMotion.fastEaseInCubic, value: isHovered)
        .onHover { hovering in
            hoveredTaskID = hovering ? task.id : (hoveredTaskID == task.id ? nil : hoveredTaskID)
        }
        .onTapGesture {
            selectedTask = task
        }
        .contextMenu {
            taskContextMenu(for: task, canPromote: true)
        }
    }

    private func completedRow(_ task: TaskItem) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    timerEngine.toggleCompletion(for: task)
                }
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.primary.opacity(0.7))
            }
            .buttonStyle(.plain)

            Text(task.title)
                .font(.callout)
                .strikethrough()
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            let tracked = task.totalDuration(at: .now)
            if tracked > 0 {
                Text(TimeFormatting.formatCompact(tracked))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            selectedTask = task
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist")
                .font(.title)
                .foregroundStyle(.tertiary)
            Text(emptyTitle)
                .font(.headline)
            Text(emptySubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("New Task") {
                onNewTask()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func promoteToTop(_ task: TaskItem) {
        let minOrder = incompleteQueue.map(\.sortOrder).min() ?? 0
        withAnimation(.snappy(duration: 0.2)) {
            task.sortOrder = minOrder - 1
            timerEngine.saveContext()
        }
    }

    @ViewBuilder
    private func taskContextMenu(for task: TaskItem, canPromote: Bool) -> some View {
        Button {
            timerEngine.toggle(task: task)
        } label: {
            Label(
                timerEngine.isRunning(task) ? "Pause Timer" : "Start Timer",
                systemImage: timerEngine.isRunning(task) ? "pause.fill" : "play.fill"
            )
        }

        if canPromote {
            Button {
                promoteToTop(task)
            } label: {
                Label("Move to Top of Queue", systemImage: "arrow.up.to.line")
            }
        }

        Menu("Move to") {
            ForEach(statusStore.orderedStatuses) { target in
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
            Label(task.isToday ? "Remove from Today" : "Focus Today", systemImage: task.isToday ? "star.slash" : "star.fill")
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
