import Combine
import Foundation
import SwiftData
import WidgetKit

@MainActor
final class WidgetSyncService {
    static let shared = WidgetSyncService()

    private var saveCancellable: AnyCancellable?
    private weak var observedContainer: ModelContainer?
    private weak var observedEngine: TimerEngine?

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    func observe(container: ModelContainer, timerEngine: TimerEngine) {
        guard !isRunningTests else { return }
        observedContainer = container
        observedEngine = timerEngine
        syncNow()

        saveCancellable?.cancel()
        saveCancellable = NotificationCenter.default.publisher(for: ModelContext.didSave)
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.syncNow()
                }
            }
    }

    func syncNow(referenceDate: Date = .now) {
        guard !isRunningTests,
              let container = observedContainer,
              let engine = observedEngine else {
            return
        }

        let context = container.mainContext
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? referenceDate

        let projects = (try? context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]))) ?? []
        let sessions = (try? context.fetch(FetchDescriptor<TimeSession>(sortBy: [SortDescriptor(\.startTime, order: .reverse)]))) ?? []

        let todaySessions = sessions.filter { $0.startTime >= startOfToday && $0.startTime < tomorrowStart }
        let todayTracked = todaySessions.reduce(0.0) { $0 + $1.elapsedDuration(at: referenceDate) }
        let todayDeep = todaySessions
            .filter { $0.elapsedDuration(at: referenceDate) >= FocusInsightsCalculator.deepWorkThresholdSeconds }
            .reduce(0.0) { $0 + $1.elapsedDuration(at: referenceDate) }

        let goalSeconds = TimeInterval(max(15, engine.dailyGoalMinutes) * 60)

        let todayTasks = tasks.filter { !$0.isArchived && $0.isIncludedInToday }
        let completedTodayCount = todayTasks.filter(\.isCompleted).count

        // Last 7 days mini-bars
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "EEEEE"
        let weeklyBars: [WidgetDayBar] = (0..<7).compactMap { offset in
            guard let dayStart = calendar.date(byAdding: .day, value: offset - 6, to: startOfToday),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                return nil
            }
            let seconds = sessions
                .filter { $0.startTime >= dayStart && $0.startTime < dayEnd }
                .reduce(0.0) { $0 + $1.elapsedDuration(at: referenceDate) }
            return WidgetDayBar(
                id: "\(offset)",
                label: dayFormatter.string(from: dayStart),
                seconds: seconds,
                progress: min(1.0, seconds / goalSeconds)
            )
        }

        // Streak
        let activeDays = Set(
            sessions
                .filter { $0.startTime <= referenceDate && $0.elapsedDuration(at: referenceDate) > 0 }
                .map { calendar.startOfDay(for: $0.startTime) }
        )
        var cursor = activeDays.contains(startOfToday)
            ? startOfToday
            : (calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday)
        var streak = 0
        while activeDays.contains(cursor) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        let activeTask = engine.activeTask
        let activeSession = engine.activeSession
        let accumulatedSeconds: TimeInterval = {
            guard let activeTask else { return 0 }
            let closed = activeTask.sessions
                .filter { !$0.isRunning }
                .reduce(0.0) { $0 + $1.elapsedDuration(at: referenceDate) }
            return closed
        }()

        let dueFormatter = DateFormatter()
        dueFormatter.dateFormat = "MMM d"

        let widgetTasks = todayTasks
            .sorted { lhs, rhs in
                let lRun = engine.isRunning(lhs)
                let rRun = engine.isRunning(rhs)
                if lRun != rRun { return lRun }
                if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
                if lhs.priority.rawValue != rhs.priority.rawValue { return lhs.priority.rawValue > rhs.priority.rawValue }
                return lhs.createdAt < rhs.createdAt
            }
            .prefix(12)
            .map { task in
                let dueLabel: String? = {
                    guard let due = task.dueDate else { return nil }
                    if calendar.isDateInToday(due) { return "Today" }
                    if due < startOfToday { return "Overdue" }
                    return dueFormatter.string(from: due)
                }()
                return WidgetTaskItem(
                    id: task.id,
                    title: task.title,
                    projectID: task.project?.id,
                    projectName: task.project?.name ?? "Inbox",
                    projectColorHex: task.project?.colorHex ?? "#64748B",
                    isCompleted: task.isCompleted,
                    isRunning: engine.isRunning(task),
                    estimatedMinutes: task.estimatedMinutes,
                    dueLabel: dueLabel,
                    priorityRawValue: task.priorityRawValue
                )
            }

        let snapshot = WidgetSnapshot(
            updatedAt: referenceDate,
            activeTaskID: activeTask?.id,
            activeTaskTitle: activeTask?.title,
            activeProjectName: activeTask?.project?.name ?? (activeTask != nil ? "Inbox" : nil),
            activeProjectColorHex: activeTask?.project?.colorHex,
            activeSessionStartTime: activeSession?.startTime,
            activeAccumulatedSeconds: accumulatedSeconds,
            focusModeRaw: engine.focusMode.rawValue,
            pomodoroDurationSeconds: TimeInterval(max(1, engine.pomodoroMinutes) * 60),
            isOnBreak: engine.isOnBreak,
            todayTrackedSeconds: todayTracked,
            dailyGoalSeconds: goalSeconds,
            deepWorkRatio: todayTracked > 0 ? (todayDeep / todayTracked) : 0,
            completedTodayCount: completedTodayCount,
            totalTodayCount: todayTasks.count,
            currentStreakDays: streak,
            weeklyBars: weeklyBars,
            projects: projects.filter { !$0.isArchived }.map {
                WidgetProjectItem(id: $0.id, name: $0.name, colorHex: $0.colorHex)
            },
            todayTasks: Array(widgetTasks)
        )

        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
