import SwiftData
import XCTest
@testable import ZeroIn

@MainActor
private final class MockNotificationScheduler: MilestoneScheduling {
    var authorizationRequests = 0
    var scheduledTitles: [String] = []
    var scheduledPomodoroTitles: [String] = []
    var cancelCount = 0

    func requestAuthorizationIfNeeded() {
        authorizationRequests += 1
    }

    func scheduleMilestones(for taskTitle: String, sessionID: UUID) {
        scheduledTitles.append(taskTitle)
    }

    func schedulePomodoroCompletion(for taskTitle: String, sessionID: UUID, durationMinutes: Int) {
        scheduledPomodoroTitles.append(taskTitle)
    }

    func cancelMilestones() {
        cancelCount += 1
    }
}

@MainActor
final class TimerEngineTests: XCTestCase {
    private var persistence: PersistenceController!
    private var notifications: MockNotificationScheduler!
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var now: Date!
    private var engine: TimerEngine!

    override func setUp() async throws {
        try await super.setUp()
        persistence = PersistenceController.inMemory()
        notifications = MockNotificationScheduler()
        suiteName = "zeroin.tests.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)!
        now = Date(timeIntervalSince1970: 1_700_000_000)
        engine = TimerEngine(
            modelContext: persistence.container.mainContext,
            notificationService: notifications,
            userDefaults: userDefaults,
            dateProvider: { [unowned self] in self.now }
        )
    }

    override func tearDown() async throws {
        engine.pause()
        userDefaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testPlayPauseResumeAccumulatesCumulativeTime() {
        let task = engine.createTask(rawInput: "Build Timer")!
        engine.play(task: task)
        XCTAssertTrue(engine.isRunning(task))
        XCTAssertEqual(notifications.scheduledTitles, ["Build Timer"])

        now = now.addingTimeInterval(300) // +5m
        engine.pause()
        XCTAssertFalse(engine.isRunning(task))
        XCTAssertEqual(task.sessions.count, 1)
        XCTAssertEqual(task.totalDuration(at: now), 300, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(notifications.cancelCount, 1)

        now = now.addingTimeInterval(120) // idle 2m
        engine.play(task: task)
        now = now.addingTimeInterval(600) // +10m
        engine.pause()

        XCTAssertEqual(task.sessions.count, 2)
        XCTAssertEqual(task.totalDuration(at: now), 900, accuracy: 0.01)
    }

    func testPlayingMultipleTasksRunsConcurrentlyAndPausesIndividually() {
        let taskA = engine.createTask(rawInput: "Task A")!
        let taskB = engine.createTask(rawInput: "Task B")!

        engine.play(task: taskA)
        now = now.addingTimeInterval(180)
        engine.play(task: taskB)

        XCTAssertTrue(engine.isRunning(taskA))
        XCTAssertTrue(engine.isRunning(taskB))
        XCTAssertEqual(engine.activeCount, 2)
        XCTAssertNotNil(taskA.activeSession)
        XCTAssertNotNil(taskB.activeSession)

        now = now.addingTimeInterval(60)
        engine.pause(task: taskA)
        XCTAssertFalse(engine.isRunning(taskA))
        XCTAssertTrue(engine.isRunning(taskB))
        XCTAssertEqual(engine.activeCount, 1)
        XCTAssertEqual(taskA.totalDuration(at: now), 240, accuracy: 0.01)
        XCTAssertEqual(taskB.totalDuration(at: now), 60, accuracy: 0.01)

        engine.pause()
        XCTAssertFalse(engine.isRunning(taskB))
        XCTAssertEqual(engine.activeCount, 0)
    }

    func testCompletingActiveTaskAutoPausesTimer() {
        let task = engine.createTask(rawInput: "Ship MVP")!
        engine.play(task: task)
        now = now.addingTimeInterval(420)

        engine.toggleCompletion(for: task)

        XCTAssertTrue(task.isCompleted)
        XCTAssertEqual(task.completedAt, now)
        XCTAssertFalse(engine.isRunning(task))
        XCTAssertNil(engine.activeTask)
        XCTAssertEqual(task.totalDuration(at: now), 420, accuracy: 0.01)
    }

    func testQuickAddAutoCreatesAndMatchesExistingProjectCaseInsensitively() throws {
        let first = try XCTUnwrap(engine.createTask(rawInput: "Setup repo #ZeroIn"))
        let createdProject = try XCTUnwrap(first.project)
        XCTAssertEqual(createdProject.name, "ZeroIn")

        let second = try XCTUnwrap(engine.createTask(rawInput: "Add tests #zeroin", startImmediately: true))
        XCTAssertEqual(second.project?.id, createdProject.id)
        XCTAssertTrue(engine.isRunning(second))

        let projects = try persistence.container.mainContext.fetch(FetchDescriptor<Project>())
        XCTAssertEqual(projects.count, 1)
    }

    func testOrphanSessionRecoveryClosesOpenSessionAtHeartbeat() throws {
        let context = persistence.container.mainContext
        let task = TaskItem(title: "Interrupted")
        let start = now!
        let orphanSession = TimeSession(startTime: start, endTime: nil, task: task)
        context.insert(task)
        context.insert(orphanSession)
        try context.save()

        let heartbeat = start.addingTimeInterval(240)
        userDefaults.set(orphanSession.id.uuidString, forKey: "zeroin.heartbeat.sessionID")
        userDefaults.set(heartbeat.timeIntervalSince1970, forKey: "zeroin.heartbeat.timestamp")

        engine.recoverOrphanSessionsIfNeeded()

        XCTAssertFalse(orphanSession.isRunning)
        XCTAssertEqual(orphanSession.duration, 240, accuracy: 0.01)
    }

    func testEditAndDeleteSessionsUpdatesTaskTotal() {
        let task = engine.createTask(rawInput: "Refactor")!
        let s1 = engine.addManualSession(to: task, startTime: now, endTime: now.addingTimeInterval(600))
        XCTAssertEqual(task.totalDuration(), 600, accuracy: 0.01)

        engine.updateSession(s1, startTime: now, endTime: now.addingTimeInterval(1200))
        XCTAssertEqual(task.totalDuration(), 1200, accuracy: 0.01)

        engine.deleteSession(s1)
        XCTAssertEqual(task.totalDuration(), 0, accuracy: 0.01)
    }

    func testKanbanStatusTransitionsOnPlayCompleteAndMove() throws {
        let task1 = try XCTUnwrap(engine.createTask(rawInput: "Design Kanban UI"))
        let task2 = try XCTUnwrap(engine.createTask(rawInput: "Polish Menu Bar"))

        XCTAssertEqual(task1.status, .todo)

        // Starting a timer automatically moves card from To Do -> In Progress
        engine.play(task: task1)
        XCTAssertEqual(task1.status, .inProgress)

        // Pausing moves the card back to To Do
        now = now.addingTimeInterval(60)
        engine.pause()
        XCTAssertEqual(task1.status, .todo)

        // Playing again moves it to In Progress, and dragging/completing to Done keeps it Done
        engine.play(task: task1)
        XCTAssertEqual(task1.status, .inProgress)

        now = now.addingTimeInterval(60)
        engine.moveTask(task1, to: .done)
        XCTAssertEqual(task1.status, .done)
        XCTAssertTrue(task1.isCompleted)
        XCTAssertFalse(engine.isRunning(task1))
        XCTAssertEqual(task1.totalDuration(at: now), 120, accuracy: 0.01)

        // Reordering within In Progress updates sortOrder
        engine.moveTask(task2, to: .inProgress, insertAt: 0, within: [task2])
        XCTAssertEqual(task2.status, .inProgress)
        XCTAssertEqual(task2.sortOrder, 0)
    }

    func testPomodoroCountdownAndToggleLastTask() throws {
        engine.focusMode = .pomodoro
        engine.pomodoroMinutes = 25

        let task = try XCTUnwrap(engine.createTask(rawInput: "Deep Work"))
        engine.play(task: task)
        XCTAssertEqual(notifications.scheduledPomodoroTitles, ["Deep Work"])
        XCTAssertEqual(engine.pomodoroRemaining, 1500, accuracy: 0.01)

        now = now.addingTimeInterval(300) // +5m
        // Note: activeSessionElapsed uses currentTime; simulate tick by pausing/checking or dateProvider
        engine.pause()
        XCTAssertEqual(task.totalDuration(at: now), 300, accuracy: 0.01)

        // Toggle active or last task resumes Deep Work
        engine.toggleActiveOrLastTask()
        XCTAssertTrue(engine.isRunning(task))
    }

    func testDuplicateTaskCopiesDetailsWithoutRecordedTime() throws {
        let project = try XCTUnwrap(engine.createProject(name: "Design", colorHex: "#7C3AED"))
        let due = now.addingTimeInterval(86_400)
        let original = try XCTUnwrap(
            engine.createTask(
                rawInput: "Wireframes",
                defaultProject: project,
                markToday: true,
                priority: .high,
                dueDate: due,
                notes: "Include mobile breakpoints"
            )
        )

        engine.play(task: original)
        now = now.addingTimeInterval(600)
        engine.pause()
        XCTAssertEqual(original.totalDuration(at: now), 600, accuracy: 0.01)

        let copy = engine.duplicateTask(original)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.title, "Wireframes (Copy)")
        XCTAssertEqual(copy.notes, "Include mobile breakpoints")
        XCTAssertEqual(copy.priority, .high)
        XCTAssertEqual(copy.dueDate, due)
        XCTAssertTrue(copy.isToday)
        XCTAssertEqual(copy.project?.id, project.id)
        XCTAssertFalse(copy.isCompleted)
        XCTAssertTrue(copy.sessions.isEmpty)
        XCTAssertEqual(copy.totalDuration(at: now), 0, accuracy: 0.01)
    }

    func testArchiveStaleTasksArchivesTasksOlderThan30DaysAndKeepsRecentOnes() throws {
        let context = persistence.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let thirtyOneDaysAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -31, to: now))
        let tenDaysAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -10, to: now))

        let staleTask = TaskItem(title: "Old Stale Task", createdAt: thirtyOneDaysAgo)
        let recentTask = TaskItem(title: "Recent Task", createdAt: tenDaysAgo)
        let runningOldTask = TaskItem(title: "Running Old Task", createdAt: thirtyOneDaysAgo)
        context.insert(staleTask)
        context.insert(recentTask)
        context.insert(runningOldTask)
        try context.save()

        engine.play(task: runningOldTask)

        let archivedCount = engine.archiveStaleTasksIfNeeded(calendar: calendar)
        XCTAssertEqual(archivedCount, 1)
        XCTAssertTrue(staleTask.isArchived)
        XCTAssertEqual(staleTask.archivedAt, now)
        XCTAssertFalse(recentTask.isArchived)
        XCTAssertNil(recentTask.archivedAt)
        XCTAssertFalse(runningOldTask.isArchived)
    }

    func testRestoreFromArchiveMovesTaskBackToMainViewAndPreventsImmediateReArchive() throws {
        let context = persistence.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let fortyDaysAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -40, to: now))

        let staleTask = TaskItem(title: "Restorable Task", createdAt: fortyDaysAgo)
        context.insert(staleTask)
        try context.save()

        XCTAssertEqual(engine.archiveStaleTasksIfNeeded(calendar: calendar), 1)
        XCTAssertTrue(staleTask.isArchived)

        engine.restoreFromArchive(staleTask)
        XCTAssertFalse(staleTask.isArchived)
        XCTAssertNil(staleTask.archivedAt)
        XCTAssertEqual(staleTask.restoredFromArchiveAt, now)

        // Running auto-archive again immediately should keep the restored task in the main view.
        XCTAssertEqual(engine.archiveStaleTasksIfNeeded(calendar: calendar), 0)
        XCTAssertFalse(staleTask.isArchived)
    }

    func testMoveTaskToTomorrowSetsDueDateAndPausesRunningTask() throws {
        let context = persistence.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let task = TaskItem(title: "Finish Rollover", dueDate: now, isToday: true)
        context.insert(task)
        try context.save()

        engine.play(task: task)
        XCTAssertTrue(engine.isRunning(task))

        engine.moveTaskToTomorrow(task, calendar: calendar)
        XCTAssertFalse(engine.isRunning(task))
        XCTAssertFalse(task.isToday)

        let tomorrowStart = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
        XCTAssertEqual(task.dueDate, tomorrowStart)
    }

    func testRollOverTodayTasksToBacklogClearsTodayWithoutTouchingCompleted() throws {
        let context = persistence.container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let todayStart = calendar.startOfDay(for: now)

        let activeToday = TaskItem(title: "Active Today", dueDate: todayStart, isToday: true)
        let completedToday = TaskItem(title: "Done Today", isCompleted: true, isToday: true)
        context.insert(activeToday)
        context.insert(completedToday)
        try context.save()

        let moved = engine.rollOverTodayTasks(toTomorrow: false, calendar: calendar)
        XCTAssertEqual(moved, 1)
        XCTAssertFalse(activeToday.isToday)
        XCTAssertNil(activeToday.dueDate)
        XCTAssertTrue(completedToday.isToday)
    }

    func testSubtasksAddToggleDeleteAndDuplicate() throws {
        let task = try XCTUnwrap(engine.createTask(rawInput: "Release Checklist"))
        let step1 = try XCTUnwrap(engine.addSubtask(title: "Build Release", to: task))
        let step2 = try XCTUnwrap(engine.addSubtask(title: "Upload Zip", to: task))

        XCTAssertEqual(task.subtaskProgressLabel, "0/2")
        engine.toggleSubtask(step1)
        XCTAssertEqual(task.subtaskProgressLabel, "1/2")

        let copy = engine.duplicateTask(task)
        XCTAssertEqual(copy.subtasks.count, 2)
        XCTAssertEqual(copy.subtaskProgressLabel, "0/2")

        engine.deleteSubtask(step2)
        XCTAssertEqual(task.subtasks.count, 1)
        XCTAssertEqual(task.subtaskProgressLabel, "1/1")
    }

    func testBoardStatusStoreAddRenameReorderAndDeleteMigratesTasks() throws {
        let suiteName = "zeroin.tests.boardStatus.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BoardStatusStore(userDefaults: defaults)
        XCTAssertEqual(store.orderedStatuses.count, 3)

        let review = try XCTUnwrap(store.addStatus(title: "In Review", symbolName: "eye.circle.fill"))
        XCTAssertEqual(store.orderedStatuses.count, 4)
        XCTAssertEqual(store.orderedStatuses[2].id, review.id)
        XCTAssertTrue(store.orderedStatuses[3].isDone)

        store.updateStatus(id: review.id, title: "QA Review", symbolName: "sparkles")
        XCTAssertEqual(store.orderedStatuses[2].title, "QA Review")
        XCTAssertEqual(store.orderedStatuses[2].symbolName, "sparkles")

        let task = try XCTUnwrap(engine.createTask(rawInput: "Verify PR"))
        engine.moveTask(task, to: review)
        XCTAssertEqual(task.customStatusID, review.id)
        XCTAssertEqual(store.resolve(for: task).id, review.id)

        store.moveStatus(id: review.id, direction: -1)
        XCTAssertEqual(store.orderedStatuses[1].id, review.id)

        store.deleteStatus(id: review.id, migratingTasksIn: [task])
        XCTAssertEqual(store.orderedStatuses.count, 3)
        XCTAssertNil(task.customStatusID)
        XCTAssertEqual(task.status, .todo)
    }

    func testPomodoroSprintCompletesAutoPausesAndStartsBreakCycle() throws {
        let task = try XCTUnwrap(engine.createTask(rawInput: "Deep Focus"))
        engine.applyPomodoroPreset(.classic)
        engine.sprintsPerCycle = 2
        engine.autoStartBreak = true

        engine.play(task: task)
        XCTAssertEqual(engine.pomodoroPhase, .focus)

        // Advance 25 minutes -> sprint completes, task auto-pauses, short break starts
        now = now.addingTimeInterval(25 * 60)
        engine.processPomodoroTick()

        XCTAssertFalse(engine.isRunning(task))
        XCTAssertEqual(engine.completedSprintsInCycle, 1)
        XCTAssertEqual(engine.pomodoroPhase, .shortBreak)
        XCTAssertTrue(engine.isOnBreak)
        XCTAssertEqual(engine.breakRemaining, 5 * 60, accuracy: 0.1)

        // Skip break and run sprint 2 -> triggers long break
        engine.skipBreak()
        XCTAssertFalse(engine.isOnBreak)
        engine.play(task: task)
        now = now.addingTimeInterval(25 * 60)
        engine.processPomodoroTick()

        XCTAssertEqual(engine.completedSprintsInCycle, 2)
        XCTAssertEqual(engine.pomodoroPhase, .longBreak)
        XCTAssertEqual(engine.breakRemaining, 15 * 60, accuracy: 0.1)
    }

    func testUndoToastRestoresCompletedAndArchivedTasks() throws {
        let task = try XCTUnwrap(engine.createTask(rawInput: "Undo Target", status: .inProgress))
        engine.toggleCompletion(for: task)
        XCTAssertTrue(task.isCompleted)
        XCTAssertNotNil(engine.undoToast)

        engine.performUndo()
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(task.status, .inProgress)
        XCTAssertNil(engine.undoToast)

        engine.archiveTask(task)
        XCTAssertTrue(task.isArchived)
        XCTAssertNotNil(engine.undoToast)

        engine.performUndo()
        XCTAssertFalse(task.isArchived)
        XCTAssertNil(engine.undoToast)

        engine.deleteTask(task)
        XCTAssertNotNil(engine.undoToast)
        engine.performUndo()
        let refetched = try persistence.container.mainContext.fetch(FetchDescriptor<TaskItem>())
        XCTAssertTrue(refetched.contains(where: { $0.id == task.id }))
    }

    func testAutoPlanDaySchedulesUnscheduledTodayTasksWithoutOverlappingBusyBlocks() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let baseDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 0))!
        now = baseDay

        let highTask = engine.createTask(rawInput: "High Priority", markToday: true, priority: .high)!
        let normalTask = engine.createTask(rawInput: "Normal Task", markToday: true, priority: .none)!
        let alreadyScheduled = engine.createTask(rawInput: "Already Planned", markToday: true)!
        let completedTask = engine.createTask(rawInput: "Done Task", markToday: true)!
        engine.toggleCompletion(for: completedTask)

        // Busy block 10:00 - 10:30 for alreadyScheduled
        let busyStart = baseDay
        let busyEnd = cal.date(byAdding: .minute, value: 30, to: busyStart)!
        engine.addManualSession(to: alreadyScheduled, startTime: busyStart, endTime: busyEnd)

        let planned = engine.autoPlanDay(targetDay: baseDay, blockMinutes: 30, bufferMinutes: 5, calendar: cal)

        XCTAssertEqual(planned, 2)
        XCTAssertEqual(highTask.sessions.count, 1)
        XCTAssertEqual(normalTask.sessions.count, 1)
        XCTAssertEqual(completedTask.sessions.count, 0)

        // High priority placed at 10:35 - 11:05 (after 10:00-10:30 + 5m buffer)
        XCTAssertEqual(highTask.sessions[0].startTime, cal.date(byAdding: .minute, value: 35, to: baseDay)!)
        XCTAssertEqual(highTask.sessions[0].endTime, cal.date(byAdding: .minute, value: 65, to: baseDay)!)

        // Normal task placed at 11:10 - 11:40 (after 11:05 + 5m buffer)
        XCTAssertEqual(normalTask.sessions[0].startTime, cal.date(byAdding: .minute, value: 70, to: baseDay)!)
        XCTAssertEqual(normalTask.sessions[0].endTime, cal.date(byAdding: .minute, value: 100, to: baseDay)!)
    }

    func testAutoPlanDayRespectsTaskEstimatedMinutes() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let baseDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 0))!
        now = baseDay

        let quickTask = engine.createTask(rawInput: "Quick reply", markToday: true, priority: .high)!
        quickTask.estimatedMinutes = 15

        let deepTask = engine.createTask(rawInput: "Deep build", markToday: true, priority: .medium)!
        deepTask.estimatedMinutes = 60

        let planned = engine.autoPlanDay(targetDay: baseDay, bufferMinutes: 5, calendar: cal)

        XCTAssertEqual(planned, 2)
        XCTAssertEqual(quickTask.sessions.first?.duration, 15 * 60)
        XCTAssertEqual(deepTask.sessions.first?.duration, 60 * 60)
    }
}
