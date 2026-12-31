import AppIntents
import Foundation
import WidgetKit

// MARK: - Shared Widget Option Enums

@available(macOS 14.0, *)
enum TimerWidgetStyleOption: String, AppEnum {
    case compact
    case minimalRing
    case detailed

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Timer Style")
    static let caseDisplayRepresentations: [TimerWidgetStyleOption: DisplayRepresentation] = [
        .compact: "Compact",
        .minimalRing: "Minimal Ring",
        .detailed: "Detailed"
    ]
}

@available(macOS 14.0, *)
enum GoalWidgetStyleOption: String, AppEnum {
    case ring
    case bar
    case sparkline

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Goal Style")
    static let caseDisplayRepresentations: [GoalWidgetStyleOption: DisplayRepresentation] = [
        .ring: "Progress Ring",
        .bar: "Linear Bar",
        .sparkline: "7-Day Sparkline"
    ]
}

@available(macOS 14.0, *)
enum WidgetThemeOption: String, AppEnum {
    case adaptive
    case monochromeDark
    case projectTint

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Theme")
    static let caseDisplayRepresentations: [WidgetThemeOption: DisplayRepresentation] = [
        .adaptive: "Adaptive",
        .monochromeDark: "Monochrome Dark",
        .projectTint: "Project Tint"
    ]
}

@available(macOS 14.0, *)
enum QueueMaxTasksOption: String, AppEnum {
    case three = "3"
    case five = "5"
    case seven = "7"

    var count: Int { Int(rawValue) ?? 5 }

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Max Tasks")
    static let caseDisplayRepresentations: [QueueMaxTasksOption: DisplayRepresentation] = [
        .three: "3 tasks",
        .five: "5 tasks",
        .seven: "7 tasks"
    ]
}

// MARK: - Widget Configuration Intents

@available(macOS 14.0, *)
struct FocusTimerWidgetConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Focus Timer Options"
    static let description = IntentDescription("Customize the ZeroIn Focus Timer widget.")

    @Parameter(title: "Style", default: .compact)
    var style: TimerWidgetStyleOption

    @Parameter(title: "Theme", default: .adaptive)
    var theme: WidgetThemeOption

    @Parameter(title: "Show Project Accent", default: true)
    var showProjectColor: Bool

    @Parameter(title: "Show Pomodoro Countdown", default: true)
    var preferPomodoro: Bool
}

@available(macOS 14.0, *)
struct TodayQueueWidgetConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Today Queue Options"
    static let description = IntentDescription("Customize which Today tasks appear in the widget.")

    @Parameter(title: "Max Tasks", default: .five)
    var maxTasks: QueueMaxTasksOption

    @Parameter(title: "Hide Completed", default: false)
    var hideCompleted: Bool

    @Parameter(title: "Show Estimates", default: true)
    var showEstimates: Bool

    @Parameter(title: "Show Due Labels", default: true)
    var showDueLabels: Bool

    @Parameter(title: "Theme", default: .adaptive)
    var theme: WidgetThemeOption
}

@available(macOS 14.0, *)
struct DailyGoalWidgetConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Daily Focus Goal Options"
    static let description = IntentDescription("Choose how your Daily Focus Goal is visualized.")

    @Parameter(title: "Style", default: .ring)
    var style: GoalWidgetStyleOption

    @Parameter(title: "Show Deep-Work Ratio", default: true)
    var showDeepWork: Bool

    @Parameter(title: "Show Streak", default: true)
    var showStreak: Bool

    @Parameter(title: "Theme", default: .adaptive)
    var theme: WidgetThemeOption
}

@available(macOS 14.0, *)
struct QuickPulseWidgetConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Quick Actions Options"
    static let description = IntentDescription("Choose shortcuts shown in the Quick Pulse widget.")

    @Parameter(title: "Show Timer Shortcut", default: true)
    var showTimerButton: Bool

    @Parameter(title: "Show Insights Shortcut", default: true)
    var showInsightsButton: Bool

    @Parameter(title: "Show New Task Shortcut", default: true)
    var showNewTaskButton: Bool

    @Parameter(title: "Theme", default: .adaptive)
    var theme: WidgetThemeOption
}

// MARK: - Interactive Widget Button Intents

@available(macOS 14.0, *)
struct ToggleActiveTimerWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Active Timer"
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        var snapshot = WidgetSnapshotStore.load()
        if snapshot.isTimerRunning {
            let elapsed = snapshot.activeSessionStartTime.map { max(0, Date().timeIntervalSince($0)) } ?? 0
            snapshot = WidgetSnapshot(
                updatedAt: .now,
                activeTaskID: snapshot.activeTaskID,
                activeTaskTitle: snapshot.activeTaskTitle,
                activeProjectName: snapshot.activeProjectName,
                activeProjectColorHex: snapshot.activeProjectColorHex,
                activeSessionStartTime: nil,
                activeAccumulatedSeconds: snapshot.activeAccumulatedSeconds + elapsed,
                focusModeRaw: snapshot.focusModeRaw,
                pomodoroDurationSeconds: snapshot.pomodoroDurationSeconds,
                isOnBreak: snapshot.isOnBreak,
                todayTrackedSeconds: snapshot.todayTrackedSeconds + elapsed,
                dailyGoalSeconds: snapshot.dailyGoalSeconds,
                deepWorkRatio: snapshot.deepWorkRatio,
                completedTodayCount: snapshot.completedTodayCount,
                totalTodayCount: snapshot.totalTodayCount,
                currentStreakDays: snapshot.currentStreakDays,
                weeklyBars: snapshot.weeklyBars,
                projects: snapshot.projects,
                todayTasks: snapshot.todayTasks.map { item in
                    WidgetTaskItem(
                        id: item.id, title: item.title, projectID: item.projectID,
                        projectName: item.projectName, projectColorHex: item.projectColorHex,
                        isCompleted: item.isCompleted, isRunning: false,
                        estimatedMinutes: item.estimatedMinutes, dueLabel: item.dueLabel,
                        priorityRawValue: item.priorityRawValue
                    )
                }
            )
            WidgetSnapshotStore.save(snapshot)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@available(macOS 14.0, *)
struct CompleteTaskWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Task ID")
    var taskID: String

    init() { self.taskID = "" }
    init(taskID: UUID) { self.taskID = taskID.uuidString }

    func perform() async throws -> some IntentResult {
        guard let uuid = UUID(uuidString: taskID) else { return .result() }
        let snapshot = WidgetSnapshotStore.load()
        let updatedTasks = snapshot.todayTasks.map { item -> WidgetTaskItem in
            guard item.id == uuid else { return item }
            return WidgetTaskItem(
                id: item.id, title: item.title, projectID: item.projectID,
                projectName: item.projectName, projectColorHex: item.projectColorHex,
                isCompleted: !item.isCompleted, isRunning: false,
                estimatedMinutes: item.estimatedMinutes, dueLabel: item.dueLabel,
                priorityRawValue: item.priorityRawValue
            )
        }
        let completedCount = updatedTasks.filter(\.isCompleted).count
        let updated = WidgetSnapshot(
            updatedAt: .now,
            activeTaskID: snapshot.activeTaskID == uuid ? nil : snapshot.activeTaskID,
            activeTaskTitle: snapshot.activeTaskID == uuid ? nil : snapshot.activeTaskTitle,
            activeProjectName: snapshot.activeTaskID == uuid ? nil : snapshot.activeProjectName,
            activeProjectColorHex: snapshot.activeTaskID == uuid ? nil : snapshot.activeProjectColorHex,
            activeSessionStartTime: snapshot.activeTaskID == uuid ? nil : snapshot.activeSessionStartTime,
            activeAccumulatedSeconds: snapshot.activeAccumulatedSeconds,
            focusModeRaw: snapshot.focusModeRaw,
            pomodoroDurationSeconds: snapshot.pomodoroDurationSeconds,
            isOnBreak: snapshot.isOnBreak,
            todayTrackedSeconds: snapshot.todayTrackedSeconds,
            dailyGoalSeconds: snapshot.dailyGoalSeconds,
            deepWorkRatio: snapshot.deepWorkRatio,
            completedTodayCount: completedCount,
            totalTodayCount: snapshot.totalTodayCount,
            currentStreakDays: snapshot.currentStreakDays,
            weeklyBars: snapshot.weeklyBars,
            projects: snapshot.projects,
            todayTasks: updatedTasks
        )
        WidgetSnapshotStore.save(updated)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
