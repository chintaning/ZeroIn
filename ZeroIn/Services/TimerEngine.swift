import AppKit
import Foundation
import Observation
import SwiftData

enum FocusMode: String, CaseIterable, Identifiable, Sendable {
    case stopwatch
    case pomodoro

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stopwatch: return "Stopwatch"
        case .pomodoro: return "Pomodoro"
        }
    }

    var symbolName: String {
        switch self {
        case .stopwatch: return "stopwatch"
        case .pomodoro: return "timer"
        }
    }
}

enum PomodoroPhase: String, Sendable {
    case focus
    case shortBreak
    case longBreak

    var label: String {
        switch self {
        case .focus: return "Focus"
        case .shortBreak: return "Short Break"
        case .longBreak: return "Long Break"
        }
    }

    var isBreak: Bool {
        self != .focus
    }
}

enum PomodoroPreset: String, CaseIterable, Identifiable, Sendable {
    case classic
    case deepWork
    case ultradian

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic: return "25 / 5 Classic"
        case .deepWork: return "50 / 10 Deep"
        case .ultradian: return "90 / 20 Flow"
        }
    }

    var focusMinutes: Int {
        switch self {
        case .classic: return 25
        case .deepWork: return 50
        case .ultradian: return 90
        }
    }

    var shortBreakMinutes: Int {
        switch self {
        case .classic: return 5
        case .deepWork: return 10
        case .ultradian: return 20
        }
    }

    var longBreakMinutes: Int {
        switch self {
        case .classic: return 15
        case .deepWork: return 20
        case .ultradian: return 30
        }
    }
}

@Observable
@MainActor
final class TimerEngine {
    private enum HeartbeatKey {
        static let sessionID = "zeroin.heartbeat.sessionID"
        static let timestamp = "zeroin.heartbeat.timestamp"
        static let lastTaskID = "zeroin.lastTaskID"
    }

    enum FocusSettingsKey {
        static let focusMode = "zeroin.focus.mode"
        static let pomodoroMinutes = "zeroin.focus.pomodoroMinutes"
        static let shortBreakMinutes = "zeroin.focus.shortBreakMinutes"
        static let longBreakMinutes = "zeroin.focus.longBreakMinutes"
        static let sprintsPerCycle = "zeroin.focus.sprintsPerCycle"
        static let autoStartBreak = "zeroin.focus.autoStartBreak"
        static let dailyGoalMinutes = "zeroin.focus.dailyGoalMinutes"
    }

    private let modelContext: ModelContext
    private let notificationService: any MilestoneScheduling
    private let userDefaults: UserDefaults
    private let dateProvider: () -> Date

    private(set) var activeSessionsByTaskID: [UUID: TimeSession] = [:]
    private(set) var activeTasksOrdered: [TaskItem] = []
    private(set) var currentTime: Date
    var pendingOpenTaskID: UUID?
    var pendingOpenTabRawValue: String?
    var pendingOpenNewTask: Bool = false

    var activeTask: TaskItem? {
        activeTasksOrdered.last
    }

    var activeSession: TimeSession? {
        guard let activeTask else { return nil }
        return activeSessionsByTaskID[activeTask.id]
    }

    var activeCount: Int {
        activeTasksOrdered.count
    }

    var focusMode: FocusMode {
        didSet {
            userDefaults.set(focusMode.rawValue, forKey: FocusSettingsKey.focusMode)
        }
    }

    var pomodoroMinutes: Int {
        didSet {
            userDefaults.set(pomodoroMinutes, forKey: FocusSettingsKey.pomodoroMinutes)
        }
    }

    var shortBreakMinutes: Int {
        didSet {
            userDefaults.set(shortBreakMinutes, forKey: FocusSettingsKey.shortBreakMinutes)
        }
    }

    var longBreakMinutes: Int {
        didSet {
            userDefaults.set(longBreakMinutes, forKey: FocusSettingsKey.longBreakMinutes)
        }
    }

    var sprintsPerCycle: Int {
        didSet {
            userDefaults.set(max(2, min(8, sprintsPerCycle)), forKey: FocusSettingsKey.sprintsPerCycle)
        }
    }

    var autoStartBreak: Bool {
        didSet {
            userDefaults.set(autoStartBreak, forKey: FocusSettingsKey.autoStartBreak)
        }
    }

    private(set) var pomodoroPhase: PomodoroPhase = .focus
    private(set) var completedSprintsInCycle: Int = 0
    private(set) var breakEndDate: Date?

    struct UndoToast: Identifiable, Equatable {
        struct TaskSnapshot: Equatable {
            struct SessionSnapshot: Equatable {
                let startTime: Date
                let endTime: Date?
                let duration: TimeInterval
            }

            struct SubtaskSnapshot: Equatable {
                let title: String
                let isCompleted: Bool
                let sortOrder: Int
            }

            let id: UUID
            let title: String
            let notes: String
            let isCompleted: Bool
            let completedAt: Date?
            let priorityRawValue: Int
            let statusRawValue: Int
            let customStatusID: UUID?
            let dueDate: Date?
            let isToday: Bool
            let sortOrder: Int
            let createdAt: Date
            let autoMatchKeyword: String
            let projectID: UUID?
            let sessions: [SessionSnapshot]
            let subtasks: [SubtaskSnapshot]
        }

        enum Action: Equatable {
            case completed(taskID: UUID, previousStatus: TaskStatus, previousCustomStatusID: UUID?)
            case reopened(taskID: UUID)
            case archived(taskID: UUID)
            case deleted(TaskSnapshot)
        }

        let id = UUID()
        let message: String
        let action: Action
    }

    private(set) var undoToast: UndoToast?
    private var undoDismissTask: Task<Void, Never>?

    var dailyGoalMinutes: Int {
        didSet {
            userDefaults.set(dailyGoalMinutes, forKey: FocusSettingsKey.dailyGoalMinutes)
        }
    }

    private var tickTask: Task<Void, Never>?

    init(
        modelContext: ModelContext,
        notificationService: any MilestoneScheduling = NotificationService.shared,
        userDefaults: UserDefaults = .standard,
        dateProvider: @escaping () -> Date = { Date() }
    ) {
        self.modelContext = modelContext
        self.notificationService = notificationService
        self.userDefaults = userDefaults
        self.dateProvider = dateProvider
        self.currentTime = dateProvider()

        let savedMode = userDefaults.string(forKey: FocusSettingsKey.focusMode) ?? FocusMode.stopwatch.rawValue
        self.focusMode = FocusMode(rawValue: savedMode) ?? .stopwatch

        let savedPomodoro = userDefaults.integer(forKey: FocusSettingsKey.pomodoroMinutes)
        self.pomodoroMinutes = savedPomodoro > 0 ? savedPomodoro : 25

        let savedShort = userDefaults.integer(forKey: FocusSettingsKey.shortBreakMinutes)
        self.shortBreakMinutes = savedShort > 0 ? savedShort : 5

        let savedLong = userDefaults.integer(forKey: FocusSettingsKey.longBreakMinutes)
        self.longBreakMinutes = savedLong > 0 ? savedLong : 15

        let savedCycle = userDefaults.integer(forKey: FocusSettingsKey.sprintsPerCycle)
        self.sprintsPerCycle = savedCycle > 0 ? max(2, min(8, savedCycle)) : 4

        if userDefaults.object(forKey: FocusSettingsKey.autoStartBreak) == nil {
            self.autoStartBreak = true
        } else {
            self.autoStartBreak = userDefaults.bool(forKey: FocusSettingsKey.autoStartBreak)
        }

        if userDefaults.object(forKey: FocusSettingsKey.dailyGoalMinutes) == nil {
            userDefaults.set(240, forKey: FocusSettingsKey.dailyGoalMinutes)
        }
        self.dailyGoalMinutes = userDefaults.integer(forKey: FocusSettingsKey.dailyGoalMinutes)
    }

    func isRunning(_ task: TaskItem) -> Bool {
        activeSessionsByTaskID[task.id] != nil
    }

    /// Cumulative elapsed time across all sessions for the currently active task.
    var activeTaskCumulativeElapsed: TimeInterval {
        guard let activeTask else { return 0 }
        return activeTask.totalDuration(at: currentTime)
    }

    /// Elapsed time of only the current active Play -> Pause session.
    var activeSessionElapsed: TimeInterval {
        guard let activeSession else { return 0 }
        return activeSession.elapsedDuration(at: currentTime)
    }

    var pomodoroTotalDuration: TimeInterval {
        TimeInterval(max(1, pomodoroMinutes) * 60)
    }

    var pomodoroRemaining: TimeInterval {
        max(0, pomodoroTotalDuration - activeSessionElapsed)
    }

    var isPomodoroCompleted: Bool {
        focusMode == .pomodoro && activeSession != nil && activeSessionElapsed >= pomodoroTotalDuration
    }

    var isOnBreak: Bool {
        focusMode == .pomodoro && pomodoroPhase.isBreak && breakEndDate != nil
    }

    var breakTotalDuration: TimeInterval {
        let mins = pomodoroPhase == .longBreak ? longBreakMinutes : shortBreakMinutes
        return TimeInterval(max(1, mins) * 60)
    }

    var breakRemaining: TimeInterval {
        guard let breakEndDate else { return 0 }
        return max(0, breakEndDate.timeIntervalSince(currentTime))
    }

    var pomodoroProgress: Double {
        if isOnBreak {
            let total = max(1, breakTotalDuration)
            return min(1, max(0, 1 - (breakRemaining / total)))
        }
        let total = max(1, pomodoroTotalDuration)
        return min(1, max(0, activeSessionElapsed / total))
    }

    var menuBarLabelText: String? {
        if isOnBreak {
            return TimeFormatting.formatMenuBarLabel(
                title: pomodoroPhase.label,
                elapsed: breakRemaining,
                prefixSymbol: "☕"
            )
        }
        guard let activeTask, activeSession != nil else { return nil }
        if focusMode == .pomodoro {
            return TimeFormatting.formatMenuBarLabel(
                title: activeTask.title,
                elapsed: pomodoroRemaining,
                prefixSymbol: "⏱"
            )
        }
        return TimeFormatting.formatMenuBarLabel(
            title: activeTask.title,
            elapsed: activeTaskCumulativeElapsed,
            prefixSymbol: "▶"
        )
    }

    /// Closes any unclosed sessions left behind by an unexpected crash or force-quit.
    func recoverOrphanSessionsIfNeeded() {
        let descriptor = FetchDescriptor<TimeSession>(
            predicate: #Predicate { $0.endTime == nil }
        )
        guard let openSessions = try? modelContext.fetch(descriptor), !openSessions.isEmpty else {
            clearHeartbeat()
            return
        }

        let storedSessionID = userDefaults.string(forKey: HeartbeatKey.sessionID)
        let storedTimestamp = userDefaults.double(forKey: HeartbeatKey.timestamp)
        let heartbeatDate = storedTimestamp > 0 ? Date(timeIntervalSince1970: storedTimestamp) : nil

        for session in openSessions {
            if let heartbeatDate, storedSessionID == session.id.uuidString {
                session.close(at: max(session.startTime, heartbeatDate))
            } else {
                session.close(at: session.startTime)
            }
        }

        saveContext()
        clearHeartbeat()
    }

    /// Moves any non-archived, non-running tasks whose latest activity is older than 30 days into the archive.
    @discardableResult
    func archiveStaleTasksIfNeeded(calendar: Calendar = .current) -> Int {
        let now = dateProvider()
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate { !$0.isArchived }
        )
        guard let tasks = try? modelContext.fetch(descriptor), !tasks.isEmpty else {
            return 0
        }

        var archivedCount = 0
        for task in tasks where task.shouldAutoArchive(relativeTo: now, calendar: calendar) {
            task.isArchived = true
            task.archivedAt = now
            archivedCount += 1
        }

        if archivedCount > 0 {
            saveContext()
        }
        return archivedCount
    }

    func archiveTask(_ task: TaskItem) {
        if isRunning(task) {
            pause(task: task)
        }
        task.isArchived = true
        task.archivedAt = dateProvider()
        saveContext()
        presentUndoToast(
            message: "Archived \"\(task.title)\"",
            action: .archived(taskID: task.id)
        )
    }

    func restoreFromArchive(_ task: TaskItem) {
        task.isArchived = false
        task.archivedAt = nil
        task.restoredFromArchiveAt = dateProvider()
        saveContext()
    }

    func moveTaskToTomorrow(_ task: TaskItem, calendar: Calendar = .current) {
        if isRunning(task) {
            pause(task: task)
        }
        let todayStart = calendar.startOfDay(for: dateProvider())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        task.isToday = false
        task.dueDate = tomorrow
        saveContext()
    }

    func moveTaskToBacklog(_ task: TaskItem, calendar: Calendar = .current) {
        if isRunning(task) {
            pause(task: task)
        }
        let todayStart = calendar.startOfDay(for: dateProvider())
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        task.isToday = false
        if let due = task.dueDate, due < endOfToday {
            task.dueDate = nil
        }
        saveContext()
    }

    @discardableResult
    func rollOverTodayTasks(toTomorrow: Bool, calendar: Calendar = .current) -> Int {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate { !$0.isCompleted && !$0.isArchived }
        )
        guard let tasks = try? modelContext.fetch(descriptor) else {
            return 0
        }

        let todayTasks = tasks.filter { $0.isIncludedInToday }
        guard !todayTasks.isEmpty else { return 0 }

        for task in todayTasks {
            if toTomorrow {
                moveTaskToTomorrow(task, calendar: calendar)
            } else {
                moveTaskToBacklog(task, calendar: calendar)
            }
        }
        return todayTasks.count
    }

    func play(task: TaskItem) {
        if isOnBreak {
            pomodoroPhase = .focus
            breakEndDate = nil
        }

        if isRunning(task) {
            return
        }

        if task.isCompleted || (task.customStatusID == nil && task.status != .inProgress) {
            task.status = .inProgress
        }

        let now = dateProvider()
        currentTime = now

        let session = TimeSession(startTime: now, endTime: nil, duration: 0, task: task)
        modelContext.insert(session)
        task.sessions.append(session)

        activeSessionsByTaskID[task.id] = session
        activeTasksOrdered.append(task)
        userDefaults.set(task.id.uuidString, forKey: HeartbeatKey.lastTaskID)
        saveContext()

        recordHeartbeat(sessionID: session.id, date: now)
        startTicker()

        notificationService.requestAuthorizationIfNeeded()
        if focusMode == .pomodoro {
            notificationService.schedulePomodoroCompletion(
                for: task.title,
                sessionID: session.id,
                durationMinutes: pomodoroMinutes
            )
        } else {
            notificationService.scheduleMilestones(for: task.title, sessionID: session.id)
        }
    }

    func pause(task: TaskItem) {
        guard let session = activeSessionsByTaskID.removeValue(forKey: task.id) else {
            return
        }

        let now = dateProvider()
        currentTime = now
        session.close(at: now)
        activeTasksOrdered.removeAll { $0.id == task.id }

        if task.status == .inProgress {
            task.status = .todo
        }

        if activeSessionsByTaskID.isEmpty {
            stopTicker()
            notificationService.cancelMilestones()
            clearHeartbeat()
        } else if let latestSession = activeSession {
            recordHeartbeat(sessionID: latestSession.id, date: now)
        }

        saveContext()
    }

    func pause() {
        stopTicker()
        notificationService.cancelMilestones()
        clearHeartbeat()

        guard !activeSessionsByTaskID.isEmpty else {
            activeTasksOrdered.removeAll()
            return
        }

        let now = dateProvider()
        currentTime = now
        for task in activeTasksOrdered {
            if let session = activeSessionsByTaskID[task.id] {
                session.close(at: now)
            }
            if task.status == .inProgress {
                task.status = .todo
            }
        }

        activeSessionsByTaskID.removeAll()
        activeTasksOrdered.removeAll()
        saveContext()
    }

    func toggle(task: TaskItem) {
        if isRunning(task) {
            pause(task: task)
        } else {
            play(task: task)
        }
    }

    /// Toggles the currently running tasks, or resumes the most recently played / first active task.
    func toggleActiveOrLastTask() {
        if !activeSessionsByTaskID.isEmpty {
            pause()
            return
        }

        let tasks = (try? modelContext.fetch(FetchDescriptor<TaskItem>(
            predicate: #Predicate { !$0.isCompleted },
            sortBy: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)]
        ))) ?? []

        if let lastIDString = userDefaults.string(forKey: HeartbeatKey.lastTaskID),
           let lastID = UUID(uuidString: lastIDString),
           let lastTask = tasks.first(where: { $0.id == lastID }) {
            play(task: lastTask)
        } else if let firstTask = tasks.first {
            play(task: firstTask)
        }
    }

    func toggleCompletion(for task: TaskItem) {
        if !task.isCompleted {
            let prevStatus = task.status
            let prevCustomID = task.customStatusID
            if isRunning(task) {
                pause(task: task)
            }
            task.status = .done
            task.completedAt = dateProvider()
            saveContext()
            presentUndoToast(
                message: "Completed \"\(task.title)\"",
                action: .completed(taskID: task.id, previousStatus: prevStatus, previousCustomStatusID: prevCustomID)
            )
        } else {
            task.status = .todo
            saveContext()
            presentUndoToast(
                message: "Reopened \"\(task.title)\"",
                action: .reopened(taskID: task.id)
            )
        }
    }

    func dismissUndoToast() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        undoToast = nil
    }

    func performUndo() {
        guard let toast = undoToast else { return }
        dismissUndoToast()

        let descriptor = FetchDescriptor<TaskItem>()
        let tasks = (try? modelContext.fetch(descriptor)) ?? []

        switch toast.action {
        case .completed(let taskID, let previousStatus, let previousCustomStatusID):
            guard let task = tasks.first(where: { $0.id == taskID }) else { return }
            task.status = previousStatus == .done ? .todo : previousStatus
            task.customStatusID = previousCustomStatusID
            saveContext()
        case .reopened(let taskID):
            guard let task = tasks.first(where: { $0.id == taskID }) else { return }
            task.status = .done
            task.completedAt = dateProvider()
            saveContext()
        case .archived(let taskID):
            guard let task = tasks.first(where: { $0.id == taskID }) else { return }
            restoreFromArchive(task)
        case .deleted(let snapshot):
            let projects = (try? modelContext.fetch(FetchDescriptor<Project>())) ?? []
            let project = snapshot.projectID.flatMap { pid in projects.first(where: { $0.id == pid }) }
            let restored = TaskItem(
                id: snapshot.id,
                title: snapshot.title,
                notes: snapshot.notes,
                isCompleted: snapshot.isCompleted,
                completedAt: snapshot.completedAt,
                priority: TaskPriority(rawValue: snapshot.priorityRawValue) ?? .none,
                status: TaskStatus(rawValue: snapshot.statusRawValue) ?? .todo,
                dueDate: snapshot.dueDate,
                isToday: snapshot.isToday,
                sortOrder: snapshot.sortOrder,
                createdAt: snapshot.createdAt,
                project: project
            )
            restored.customStatusID = snapshot.customStatusID
            restored.autoMatchKeyword = snapshot.autoMatchKeyword
            modelContext.insert(restored)
            for s in snapshot.sessions {
                let session = TimeSession(startTime: s.startTime, endTime: s.endTime, duration: s.duration, task: restored)
                modelContext.insert(session)
                restored.sessions.append(session)
            }
            for sub in snapshot.subtasks {
                let subtask = SubtaskItem(title: sub.title, isCompleted: sub.isCompleted, sortOrder: sub.sortOrder, task: restored)
                modelContext.insert(subtask)
                restored.subtasks.append(subtask)
            }
            saveContext()
        }
    }

    private func presentUndoToast(message: String, action: UndoToast.Action) {
        undoDismissTask?.cancel()
        undoToast = UndoToast(message: message, action: action)
        undoDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.undoToast = nil
        }
    }

    func moveTask(_ task: TaskItem, to status: TaskStatus, insertAt targetIndex: Int? = nil, within columnTasks: [TaskItem] = []) {
        let wasCompleted = task.isCompleted
        let prevStatus = task.status
        let prevCustomID = task.customStatusID

        if status == .done, isRunning(task) {
            pause(task: task)
        }

        let now = dateProvider()
        task.status = status
        if status == .done {
            task.completedAt = now
        }

        if let targetIndex {
            var ordered = columnTasks.filter { $0.id != task.id }
            let clamped = max(0, min(targetIndex, ordered.count))
            ordered.insert(task, at: clamped)
            for (index, item) in ordered.enumerated() {
                item.sortOrder = index
            }
        } else if !columnTasks.isEmpty {
            let maxOrder = columnTasks.filter { $0.id != task.id }.map(\.sortOrder).max() ?? -1
            task.sortOrder = maxOrder + 1
        }

        saveContext()
        if status == .done && !wasCompleted {
            presentUndoToast(
                message: "Completed \"\(task.title)\"",
                action: .completed(taskID: task.id, previousStatus: prevStatus, previousCustomStatusID: prevCustomID)
            )
        }
    }

    func moveTask(_ task: TaskItem, to boardStatus: BoardStatus, insertAt targetIndex: Int? = nil, within columnTasks: [TaskItem] = []) {
        if let builtIn = boardStatus.builtInStatus {
            moveTask(task, to: builtIn, insertAt: targetIndex, within: columnTasks)
            return
        }

        task.status = .inProgress
        task.customStatusID = boardStatus.id

        if let targetIndex {
            var ordered = columnTasks.filter { $0.id != task.id }
            let clamped = max(0, min(targetIndex, ordered.count))
            ordered.insert(task, at: clamped)
            for (index, item) in ordered.enumerated() {
                item.sortOrder = index
            }
        } else if !columnTasks.isEmpty {
            let maxOrder = columnTasks.filter { $0.id != task.id }.map(\.sortOrder).max() ?? -1
            task.sortOrder = maxOrder + 1
        }

        saveContext()
    }

    @discardableResult
    func createTask(
        rawInput: String,
        defaultProject: Project? = nil,
        markToday: Bool = false,
        priority: TaskPriority = .none,
        status: TaskStatus = .todo,
        dueDate: Date? = nil,
        notes: String = "",
        startImmediately: Bool = false
    ) -> TaskItem? {
        let parsed = QuickAddParser.parse(rawInput, referenceDate: dateProvider())
        guard !parsed.title.isEmpty else { return nil }

        let resolvedProject: Project?
        if let projectName = parsed.projectName {
            resolvedProject = findOrCreateProject(named: projectName)
        } else {
            resolvedProject = defaultProject
        }

        let resolvedDueDate = dueDate ?? parsed.dueDate
        let nextOrder = nextSortOrder(in: resolvedProject)
        let task = TaskItem(
            title: parsed.title,
            notes: notes,
            priority: priority,
            status: status,
            dueDate: resolvedDueDate,
            isToday: markToday,
            sortOrder: nextOrder,
            createdAt: dateProvider(),
            project: resolvedProject
        )

        modelContext.insert(task)
        saveContext()

        if startImmediately {
            play(task: task)
        }

        return task
    }

    @discardableResult
    func createProject(
        name: String,
        colorHex: String? = nil,
        iconName: String = ProjectIconPalette.defaultIcon,
        notes: String = "",
        isPinned: Bool = false,
        defaultPriority: TaskPriority = .none
    ) -> Project? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let existingProjects = (try? modelContext.fetch(FetchDescriptor<Project>())) ?? []
        let resolvedHex = colorHex ?? ProjectPalette.nextColorHex(existingCount: existingProjects.count)
        let nextOrder = (existingProjects.map(\.sortOrder).max() ?? -1) + 1

        let project = Project(
            name: trimmed,
            colorHex: resolvedHex,
            iconName: iconName,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            isPinned: isPinned,
            defaultPriority: defaultPriority,
            createdAt: dateProvider(),
            sortOrder: nextOrder
        )
        modelContext.insert(project)
        saveContext()
        return project
    }

    @discardableResult
    func duplicateTask(_ task: TaskItem) -> TaskItem {
        let nextOrder = nextSortOrder(in: task.project)
        let copy = TaskItem(
            title: "\(task.title) (Copy)",
            notes: task.notes,
            isCompleted: false,
            completedAt: nil,
            priority: task.priority,
            status: task.status == .done ? .todo : task.status,
            dueDate: task.dueDate,
            isToday: task.isToday,
            sortOrder: nextOrder,
            createdAt: dateProvider(),
            project: task.project
        )
        modelContext.insert(copy)
        for subtask in task.sortedSubtasks {
            let copiedSubtask = SubtaskItem(
                title: subtask.title,
                isCompleted: false,
                sortOrder: subtask.sortOrder,
                createdAt: dateProvider(),
                task: copy
            )
            modelContext.insert(copiedSubtask)
            copy.subtasks.append(copiedSubtask)
        }
        saveContext()
        return copy
    }

    @discardableResult
    func addSubtask(title: String, to task: TaskItem) -> SubtaskItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nextOrder = (task.subtasks.map(\.sortOrder).max() ?? -1) + 1
        let subtask = SubtaskItem(
            title: trimmed,
            isCompleted: false,
            sortOrder: nextOrder,
            createdAt: dateProvider(),
            task: task
        )
        modelContext.insert(subtask)
        task.subtasks.append(subtask)
        saveContext()
        return subtask
    }

    func toggleSubtask(_ subtask: SubtaskItem) {
        subtask.isCompleted.toggle()
        saveContext()
    }

    func deleteSubtask(_ subtask: SubtaskItem) {
        modelContext.delete(subtask)
        saveContext()
    }

    func deleteTask(_ task: TaskItem) {
        if isRunning(task) {
            pause(task: task)
        }
        let snapshot = UndoToast.TaskSnapshot(
            id: task.id,
            title: task.title,
            notes: task.notes,
            isCompleted: task.isCompleted,
            completedAt: task.completedAt,
            priorityRawValue: task.priorityRawValue,
            statusRawValue: task.statusRawValue,
            customStatusID: task.customStatusID,
            dueDate: task.dueDate,
            isToday: task.isToday,
            sortOrder: task.sortOrder,
            createdAt: task.createdAt,
            autoMatchKeyword: task.autoMatchKeyword,
            projectID: task.project?.id,
            sessions: task.sessions.map {
                .init(startTime: $0.startTime, endTime: $0.endTime, duration: $0.duration)
            },
            subtasks: task.subtasks.map {
                .init(title: $0.title, isCompleted: $0.isCompleted, sortOrder: $0.sortOrder)
            }
        )
        let title = task.title
        modelContext.delete(task)
        saveContext()
        presentUndoToast(
            message: "Deleted \"\(title)\"",
            action: .deleted(snapshot)
        )
    }

    func deleteProject(_ project: Project) {
        for active in activeTasksOrdered where active.project?.id == project.id {
            active.project = nil
        }
        modelContext.delete(project)
        saveContext()
    }

    func updateSession(_ session: TimeSession, startTime: Date, endTime: Date) {
        session.updateInterval(start: startTime, end: endTime)
        saveContext()
    }

    func deleteSession(_ session: TimeSession) {
        if let match = activeSessionsByTaskID.first(where: { $0.value.id == session.id }) {
            activeSessionsByTaskID.removeValue(forKey: match.key)
            activeTasksOrdered.removeAll { $0.id == match.key }
            if activeSessionsByTaskID.isEmpty {
                stopTicker()
                notificationService.cancelMilestones()
                clearHeartbeat()
            }
        }
        modelContext.delete(session)
        saveContext()
    }

    @discardableResult
    func addManualSession(to task: TaskItem, startTime: Date, endTime: Date) -> TimeSession {
        let clampedEnd = max(startTime, endTime)
        let session = TimeSession(startTime: startTime, endTime: clampedEnd, task: task)
        modelContext.insert(session)
        task.sessions.append(session)
        saveContext()
        return session
    }

    @discardableResult
    func autoPlanDay(
        targetDay: Date? = nil,
        blockMinutes: Int = 30,
        bufferMinutes: Int = 5,
        workStartHour: Int = 9,
        workEndHour: Int = 21,
        calendar: Calendar = .current
    ) -> Int {
        let now = dateProvider()
        let day = targetDay ?? now
        let startOfDay = calendar.startOfDay(for: day)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay),
              let workStart = calendar.date(bySettingHour: workStartHour, minute: 0, second: 0, of: startOfDay),
              let workEnd = calendar.date(bySettingHour: workEndHour, minute: 0, second: 0, of: startOfDay) else {
            return 0
        }

        let allTasks = (try? modelContext.fetch(FetchDescriptor<TaskItem>())) ?? []
        let allSessions = (try? modelContext.fetch(FetchDescriptor<TimeSession>())) ?? []

        // Busy intervals already on targetDay
        var busyIntervals: [(start: Date, end: Date)] = allSessions.compactMap { session in
            let sEnd = session.endTime ?? now
            guard sEnd > startOfDay, session.startTime < endOfDay else { return nil }
            return (max(startOfDay, session.startTime), min(endOfDay, sEnd))
        }

        // Tasks already having a block on targetDay
        let scheduledTaskIDs = Set(
            allSessions.compactMap { session -> UUID? in
                let sEnd = session.endTime ?? now
                guard sEnd > startOfDay, session.startTime < endOfDay else { return nil }
                return session.task?.id
            }
        )

        let candidates = allTasks.filter { task in
            guard !task.isCompleted, !task.isArchived, !scheduledTaskIDs.contains(task.id) else {
                return false
            }
            if task.isIncludedInToday { return true }
            if let due = task.dueDate {
                return calendar.isDate(due, inSameDayAs: startOfDay) || due < startOfDay
            }
            return false
        }
        .sorted { lhs, rhs in
            if lhs.isIncludedInToday != rhs.isIncludedInToday {
                return lhs.isIncludedInToday
            }
            if lhs.priority.rawValue != rhs.priority.rawValue {
                return lhs.priority.rawValue > rhs.priority.rawValue
            }
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.createdAt < rhs.createdAt
        }

        guard !candidates.isEmpty else { return 0 }

        // Start from next 15-minute boundary if planning today
        let earliestStart: Date
        if calendar.isDate(startOfDay, inSameDayAs: now) {
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            let minute = comps.minute ?? 0
            let roundedMinute = ((minute + 14) / 15) * 15
            let baseHour = (comps.hour ?? 0) + (roundedMinute >= 60 ? 1 : 0)
            let finalMinute = roundedMinute % 60
            let roundedNow = calendar.date(bySettingHour: min(23, baseHour), minute: finalMinute, second: 0, of: startOfDay) ?? now
            earliestStart = max(workStart, roundedNow)
        } else {
            earliestStart = workStart
        }

        let bufferDuration = TimeInterval(max(0, bufferMinutes) * 60)
        let stepDuration: TimeInterval = 15 * 60

        var cursor = earliestStart
        var plannedCount = 0

        for task in candidates {
            let taskMinutes: Int
            if task.estimatedMinutes > 0 {
                taskMinutes = task.estimatedMinutes
            } else if IntelligenceService.shared.isEnabled {
                taskMinutes = IntelligenceService.shared.estimateMinutesHeuristic(title: task.title, notes: task.notes)
            } else {
                taskMinutes = blockMinutes
            }
            let blockDuration = TimeInterval(max(15, taskMinutes) * 60)

            while cursor.addingTimeInterval(blockDuration) <= workEnd {
                let candidateEnd = cursor.addingTimeInterval(blockDuration)
                let overlapping = busyIntervals.first { interval in
                    cursor < interval.end && candidateEnd > interval.start
                }
                if let conflict = overlapping {
                    // Jump past the conflicting block (aligned to 5m)
                    let nextTime = conflict.end.addingTimeInterval(bufferDuration)
                    cursor = max(cursor.addingTimeInterval(stepDuration), nextTime)
                } else {
                    let session = TimeSession(startTime: cursor, endTime: candidateEnd, task: task)
                    modelContext.insert(session)
                    task.sessions.append(session)
                    busyIntervals.append((cursor, candidateEnd))
                    plannedCount += 1
                    cursor = candidateEnd.addingTimeInterval(bufferDuration)
                    break
                }
            }
        }

        if plannedCount > 0 {
            saveContext()
        }
        return plannedCount
    }

    func saveContext() {
        try? modelContext.save()
    }

    // MARK: - Private Helpers

    private func findOrCreateProject(named name: String) -> Project {
        let projects = (try? modelContext.fetch(FetchDescriptor<Project>())) ?? []
        if let existing = projects.first(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) {
            if existing.isArchived {
                existing.isArchived = false
            }
            return existing
        }

        let newProject = Project(
            name: name,
            colorHex: ProjectPalette.nextColorHex(existingCount: projects.count),
            createdAt: dateProvider(),
            sortOrder: (projects.map(\.sortOrder).max() ?? -1) + 1
        )
        modelContext.insert(newProject)
        return newProject
    }

    private func nextSortOrder(in project: Project?) -> Int {
        let tasks = (try? modelContext.fetch(FetchDescriptor<TaskItem>())) ?? []
        let scoped = tasks.filter { $0.project?.id == project?.id }
        return (scoped.map(\.sortOrder).max() ?? -1) + 1
    }

    func applyPomodoroPreset(_ preset: PomodoroPreset) {
        focusMode = .pomodoro
        pomodoroMinutes = preset.focusMinutes
        shortBreakMinutes = preset.shortBreakMinutes
        longBreakMinutes = preset.longBreakMinutes
    }

    func skipBreak() {
        guard pomodoroPhase.isBreak else { return }
        if pomodoroPhase == .longBreak {
            completedSprintsInCycle = 0
        }
        pomodoroPhase = .focus
        breakEndDate = nil
        if activeSessionsByTaskID.isEmpty {
            stopTicker()
        }
    }

    func resumeAfterBreak(from tasks: [TaskItem] = []) {
        skipBreak()
        toggleActiveOrLastTask()
        if activeTask == nil, let first = tasks.first {
            play(task: first)
        }
    }

    func processPomodoroTick() {
        guard focusMode == .pomodoro else { return }
        let now = dateProvider()
        currentTime = now

        if pomodoroPhase == .focus,
           let task = activeTask,
           let session = activeSession,
           session.elapsedDuration(at: now) >= pomodoroTotalDuration {
            pause(task: task)
            playCompletionChime()

            completedSprintsInCycle += 1
            if autoStartBreak {
                let isLong = completedSprintsInCycle >= sprintsPerCycle
                pomodoroPhase = isLong ? .longBreak : .shortBreak
                breakEndDate = now.addingTimeInterval(breakTotalDuration)
                startTicker()
            } else if completedSprintsInCycle >= sprintsPerCycle {
                completedSprintsInCycle = 0
            }
        } else if pomodoroPhase.isBreak, let end = breakEndDate, now >= end {
            playCompletionChime()
            if pomodoroPhase == .longBreak {
                completedSprintsInCycle = 0
            }
            pomodoroPhase = .focus
            breakEndDate = nil
            if activeSessionsByTaskID.isEmpty {
                stopTicker()
            }
        }
    }

    private func playCompletionChime() {
        if Bundle.main.bundleURL.pathExtension == "app" {
            NSSound(named: "Glass")?.play()
        }
    }

    private func startTicker() {
        stopTicker()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                let now = self.dateProvider()
                self.currentTime = now
                if let sessionID = self.activeSession?.id {
                    self.recordHeartbeat(sessionID: sessionID, date: now)
                }
                self.processPomodoroTick()
            }
        }
    }

    private func stopTicker() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func recordHeartbeat(sessionID: UUID, date: Date) {
        userDefaults.set(sessionID.uuidString, forKey: HeartbeatKey.sessionID)
        userDefaults.set(date.timeIntervalSince1970, forKey: HeartbeatKey.timestamp)
    }

    private func clearHeartbeat() {
        userDefaults.removeObject(forKey: HeartbeatKey.sessionID)
        userDefaults.removeObject(forKey: HeartbeatKey.timestamp)
    }
}
