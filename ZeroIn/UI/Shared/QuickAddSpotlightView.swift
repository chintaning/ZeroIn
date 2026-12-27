import SwiftData
import SwiftUI

struct QuickAddSpotlightView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    @Query(
        filter: #Predicate<TaskItem> { !$0.isCompleted && !$0.isArchived },
        sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)]
    )
    private var activeTasks: [TaskItem]

    @Query(
        filter: #Predicate<Project> { !$0.isArchived },
        sort: [SortDescriptor(\Project.sortOrder)]
    )
    private var projects: [Project]

    let onClose: () -> Void

    @State private var query = ""
    @State private var isAIParsing = false
    @FocusState private var isFocused: Bool

    private var parsed: QuickAddResult {
        QuickAddParser.parse(query)
    }

    private var matchingTasks: [TaskItem] {
        let trimmed = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return activeTasks
            .filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            .prefix(4)
            .map { $0 }
    }

    private var canSubmit: Bool {
        !parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                TextField("Quick add task (#Project @today @tomorrow)...", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(.title3, design: .rounded).weight(.medium))
                    .focused($isFocused)
                    .onSubmit {
                        submit(startImmediately: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
                    }
                    .onExitCommand {
                        onClose()
                    }

                if canSubmit {
                    Button {
                        submit(startImmediately: true)
                    } label: {
                        Label("Add & Start", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                    }
                    .buttonStyle(.plain)
                    .help("⌘Return")
                }

                Text("ESC")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if canSubmit || !matchingTasks.isEmpty {
                Divider().opacity(0.45)
            }

            if canSubmit {
                HStack(spacing: 8) {
                    Text("Create:")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(parsed.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)

                    if let project = parsed.projectName {
                        Text("#\(project)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }

                    if let due = parsed.dueDate {
                        Text(due.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }

                    Spacer()
                    Text("↵ Add  ·  ⌘↵ Add & Play")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.025))
            }

            if !matchingTasks.isEmpty {
                Divider().opacity(0.35)
                VStack(spacing: 4) {
                    ForEach(matchingTasks) { task in
                        let isRunning = timerEngine.isRunning(task)
                        HStack(spacing: 8) {
                            Image(systemName: task.project?.iconName ?? "circle")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(task.title)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                timerEngine.toggle(task: task)
                                onClose()
                            } label: {
                                Image(systemName: isRunning ? "pause.fill" : "play.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isRunning ? themeManager.accentForeground(for: colorScheme) : .secondary)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(isRunning ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .frame(width: 560)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(ZeroInUI.canvasBackground(for: colorScheme).opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
        .padding(.horizontal, 44)
        .padding(.top, 24)
        .padding(.bottom, 52)
        .preferredColorScheme(themeManager.appearanceMode.colorScheme)
        .tint(themeManager.accentColor)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private func submit(startImmediately: Bool) {
        guard canSubmit, !isAIParsing else { return }
        let raw = query
        if IntelligenceService.shared.isEnabled {
            isAIParsing = true
            let projectNames = projects.map(\.name)
            let projectsSnapshot = projects
            Task { @MainActor in
                let ai = await IntelligenceService.shared.parseNaturalLanguageTask(raw, existingProjects: projectNames)
                let matchedProject = ai.projectName.flatMap { name in
                    projectsSnapshot.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
                }
                let created = timerEngine.createTask(
                    rawInput: ai.title,
                    defaultProject: matchedProject,
                    markToday: ai.dueDate.map { Calendar.current.isDateInToday($0) } ?? (parsed.dueDate == nil),
                    priority: ai.priority,
                    dueDate: ai.dueDate,
                    startImmediately: startImmediately
                )
                if let created {
                    if ai.estimatedMinutes > 0 {
                        created.estimatedMinutes = ai.estimatedMinutes
                    }
                    if !ai.autoMatchKeywords.isEmpty && created.autoMatchKeyword.isEmpty {
                        created.autoMatchKeyword = ai.autoMatchKeywords.joined(separator: ", ")
                    }
                    for sub in ai.subtasks {
                        _ = timerEngine.addSubtask(title: sub, to: created)
                    }
                    timerEngine.saveContext()
                }
                isAIParsing = false
                query = ""
                onClose()
            }
        } else {
            _ = timerEngine.createTask(
                rawInput: raw,
                markToday: parsed.dueDate == nil,
                startImmediately: startImmediately
            )
            query = ""
            onClose()
        }
    }
}
