import AppIntents
import Foundation
import SwiftData

@available(macOS 14.0, *)
struct AddTaskToZeroInIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task to ZeroIn"
    static let description = IntentDescription("Create a new task in ZeroIn using natural language.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Task")
    var taskText: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = PersistenceController.shared.container.mainContext
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        let parsed = await IntelligenceService.shared.parseNaturalLanguageTask(
            taskText,
            existingProjects: projects.map(\.name)
        )

        let matchedProject: Project? = parsed.projectName.flatMap { name in
            projects.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        }

        let task = TaskItem(
            title: parsed.title.isEmpty ? taskText : parsed.title,
            priority: parsed.priority,
            dueDate: parsed.dueDate,
            isToday: parsed.dueDate.map { Calendar.current.isDateInToday($0) } ?? true,
            project: matchedProject
        )
        task.autoMatchKeyword = parsed.autoMatchKeywords.joined(separator: ", ")
        context.insert(task)
        try? context.save()

        return .result(dialog: "Added \"\(task.title)\" to ZeroIn.")
    }
}

@available(macOS 14.0, *)
struct StartTaskTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Task Timer in ZeroIn"
    static let description = IntentDescription("Start tracking time on a matching task in ZeroIn.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Task Name")
    var taskName: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = PersistenceController.shared.container.mainContext
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { !$0.isCompleted && !$0.isArchived }
        )
        let tasks = (try? context.fetch(descriptor)) ?? []
        guard let match = tasks.first(where: { $0.title.localizedCaseInsensitiveContains(taskName) }) else {
            return .result(dialog: "Couldn't find an active task matching \"\(taskName)\".")
        }

        let session = TimeSession(startTime: .now, endTime: nil, duration: 0, task: match)
        context.insert(session)
        match.sessions.append(session)
        try? context.save()
        return .result(dialog: "Started timer for \"\(match.title)\".")
    }
}

@available(macOS 14.0, *)
struct ZeroInTodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Today's Focus Summary"
    static let description = IntentDescription("Check how much time you've tracked today in ZeroIn.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = PersistenceController.shared.container.mainContext
        let todayStart = Calendar.current.startOfDay(for: .now)
        let sessions = (try? context.fetch(FetchDescriptor<TimeSession>())) ?? []
        let todaySeconds = sessions
            .filter { $0.startTime >= todayStart }
            .reduce(0.0) { $0 + $1.elapsedDuration() }
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>())) ?? []
        let remaining = tasks.filter { !$0.isCompleted && !$0.isArchived && $0.isIncludedInToday }.count

        return .result(
            dialog: "You've tracked \(TimeFormatting.formatCompact(todaySeconds)) today with \(remaining) Today task\(remaining == 1 ? "" : "s") remaining."
        )
    }
}

@available(macOS 14.0, *)
struct ZeroInShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskToZeroInIntent(),
            phrases: [
                "Add a task in \(.applicationName)",
                "Create a task in \(.applicationName)"
            ],
            shortTitle: "Add Task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: StartTaskTimerIntent(),
            phrases: [
                "Start a timer in \(.applicationName)",
                "Focus on a task in \(.applicationName)"
            ],
            shortTitle: "Start Timer",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: ZeroInTodaySummaryIntent(),
            phrases: [
                "How much time did I track in \(.applicationName)",
                "Today's summary in \(.applicationName)"
            ],
            shortTitle: "Today's Summary",
            systemImageName: "clock"
        )
    }
}
