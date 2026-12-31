import Foundation
import SwiftData
import XCTest
@testable import ZeroIn

@MainActor
final class AutoTrackingServiceTests: XCTestCase {
    private var controller: PersistenceController!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var currentDate: Date!
    private var idleSeconds: TimeInterval!
    private var frontmostApp: (appName: String, bundleID: String)?
    private var windowTitle: String?
    private var promptedTasks: [(taskID: UUID, appName: String, windowTitle: String?)] = []
    private var service: AutoTrackingService!

    override func setUpWithError() throws {
        controller = PersistenceController.inMemory()
        context = controller.container.mainContext
        suiteName = "zeroin.tests.autoTracking.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        currentDate = Date(timeIntervalSince1970: 1_760_000_000)
        idleSeconds = 0
        frontmostApp = ("After Effects", "com.adobe.AfterEffects")
        windowTitle = nil
        promptedTasks = []

        service = AutoTrackingService(
            modelContext: context,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate },
            idleSecondsProvider: { [unowned self] in self.idleSeconds },
            frontmostAppProvider: { [unowned self] in self.frontmostApp },
            windowTitleProvider: { [unowned self] in self.windowTitle },
            matchPromptHandler: { [unowned self] task, appName, title in
                self.promptedTasks.append((task.id, appName, title))
            }
        )
    }

    override func tearDownWithError() throws {
        service.handleAppWillTerminate()
        defaults.removePersistentDomain(forName: suiteName)
        service = nil
        defaults = nil
        context = nil
        controller = nil
    }

    func testDisabledByDefaultAndAppSwitchingRecordsSeparateSessions() throws {
        XCTAssertFalse(service.isEnabled)
        XCTAssertNil(service.activeSession)

        service.isEnabled = true
        XCTAssertEqual(service.activeSession?.appName, "After Effects")

        currentDate = currentDate.addingTimeInterval(300)
        service.handleAppActivated(appName: "Google Chrome", bundleID: "com.google.Chrome")
        XCTAssertEqual(service.activeSession?.appName, "Google Chrome")

        currentDate = currentDate.addingTimeInterval(120)
        service.isEnabled = false
        XCTAssertNil(service.activeSession)

        let sessions = try context.fetch(FetchDescriptor<AppUsageSession>(sortBy: [SortDescriptor(\.startTime)]))
        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions[0].appName, "After Effects")
        XCTAssertEqual(sessions[0].elapsedDuration(), 300, accuracy: 0.1)
        XCTAssertEqual(sessions[1].appName, "Google Chrome")
        XCTAssertEqual(sessions[1].elapsedDuration(), 120, accuracy: 0.1)
    }

    func testIdleCutoffEndsSessionAtLastInputAndResumesWhenInputReturns() throws {
        service.idleLimitMinutes = 5
        service.isEnabled = true
        let start = currentDate!

        // Advance 8 minutes, with 5 minutes of idle (so last input was at +3m)
        currentDate = start.addingTimeInterval(480)
        idleSeconds = 300
        service.checkIdleState()

        XCTAssertTrue(service.isIdlePaused)
        XCTAssertNil(service.activeSession)

        let sessionsAfterIdle = try context.fetch(FetchDescriptor<AppUsageSession>())
        XCTAssertEqual(sessionsAfterIdle.count, 1)
        XCTAssertEqual(sessionsAfterIdle[0].endTime, start.addingTimeInterval(180))
        XCTAssertEqual(sessionsAfterIdle[0].elapsedDuration(), 180, accuracy: 0.1)

        // Input returns
        currentDate = start.addingTimeInterval(600)
        idleSeconds = 1
        service.checkIdleState()

        XCTAssertFalse(service.isIdlePaused)
        XCTAssertEqual(service.activeSession?.appName, "After Effects")
    }

    func testSleepPauseExcludedAppsAndDelete() throws {
        service.isEnabled = true
        currentDate = currentDate.addingTimeInterval(60)
        service.handleSystemSleepOrLock()
        XCTAssertNil(service.activeSession)

        currentDate = currentDate.addingTimeInterval(120)
        service.handleSystemUnlock()
        XCTAssertEqual(service.activeSession?.appName, "After Effects")

        service.excludeApp(bundleID: "com.google.Chrome", appName: "Google Chrome")
        currentDate = currentDate.addingTimeInterval(60)
        service.handleAppActivated(appName: "Google Chrome", bundleID: "com.google.Chrome")
        XCTAssertNil(service.activeSession)

        service.deleteAllSessions(on: currentDate)
        let remaining = try context.fetch(FetchDescriptor<AppUsageSession>())
        XCTAssertTrue(remaining.isEmpty)
    }

    func testOneClickAssignToTaskRespectsToggleAndPreventsDoubleAssign() throws {
        let engine = TimerEngine(
            modelContext: context,
            notificationService: NotificationService.shared,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate }
        )
        let task = try XCTUnwrap(engine.createTask(rawInput: "Client Edit"))

        service.isEnabled = true
        currentDate = currentDate.addingTimeInterval(600)
        service.isEnabled = false

        let fetched = try context.fetch(FetchDescriptor<AppUsageSession>())
        let session = try XCTUnwrap(fetched.first)

        // When feature is disabled, assign is a no-op
        service.isAssignToTaskEnabled = false
        service.assignSession(session, to: task, timerEngine: engine)
        XCTAssertFalse(session.isAssigned)
        XCTAssertEqual(task.sessions.count, 0)

        // When enabled, 1-click assign creates a manual TimeSession and marks assigned
        service.isAssignToTaskEnabled = true
        service.assignSession(session, to: task, timerEngine: engine)
        XCTAssertTrue(session.isAssigned)
        XCTAssertEqual(task.sessions.count, 1)
        XCTAssertEqual(task.totalDuration(), 600, accuracy: 0.1)

        // Second assign is prevented
        service.assignSession(session, to: task, timerEngine: engine)
        XCTAssertEqual(task.sessions.count, 1)
    }

    func testWindowTitleAutoMatchesTaskAndLogsTimeDirectly() throws {
        let engine = TimerEngine(
            modelContext: context,
            notificationService: NotificationService.shared,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate }
        )
        service.timerEngine = engine

        let task = try XCTUnwrap(engine.createTask(rawInput: "Client Reel Edit"))
        task.autoMatchKeyword = "Client_Reel, Reel_v4"
        try context.save()

        service.isWindowTitleTrackingEnabled = true
        service.isAutoLogMatchedTasksEnabled = true
        service.autoMatchMode = .autoStart
        windowTitle = "After Effects — Client_Reel_v2.aep"
        service.isEnabled = true

        // Waits for minimum dwell time before auto-starting
        XCTAssertNil(service.autoStartedTask)
        XCTAssertFalse(engine.isRunning(task))

        currentDate = currentDate.addingTimeInterval(TimeInterval(service.autoMatchMinimumMinutes * 60))
        service.checkIdleState()

        XCTAssertEqual(service.autoStartedTask?.id, task.id)
        XCTAssertTrue(engine.isRunning(task))
        XCTAssertNil(service.activeSession)

        // Advance 2 minutes and switch to an unmatched window title
        currentDate = currentDate.addingTimeInterval(120)
        windowTitle = "Untitled Project"
        service.checkIdleState()

        XCTAssertNil(service.autoStartedTask)
        XCTAssertFalse(engine.isRunning(task))
        XCTAssertEqual(service.activeSession?.windowTitle, "Untitled Project")
        XCTAssertEqual(task.sessions.count, 1)
        XCTAssertEqual(task.totalDuration(), 120, accuracy: 0.1)
    }

    func testProjectNameAndAppNameMatchingSelectsProjectTask() throws {
        let engine = TimerEngine(
            modelContext: context,
            notificationService: NotificationService.shared,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate }
        )
        service.timerEngine = engine

        let project = try XCTUnwrap(engine.createProject(name: "ZeroIn"))
        let backlogTask = try XCTUnwrap(engine.createTask(rawInput: "Fix bug", defaultProject: project, markToday: false))
        let todayTask = try XCTUnwrap(engine.createTask(rawInput: "Polish UI", defaultProject: project, markToday: true))
        _ = backlogTask

        service.isWindowTitleTrackingEnabled = true
        service.isAutoLogMatchedTasksEnabled = true
        service.autoMatchMode = .autoStart

        // Window title contains project name "ZeroIn" -> prefers Today task in that project
        frontmostApp = ("Xcode", "com.apple.dt.Xcode")
        windowTitle = "ZeroIn — BentoWorkspaceView.swift"
        service.isEnabled = true

        currentDate = currentDate.addingTimeInterval(TimeInterval(service.autoMatchMinimumMinutes * 60))
        service.checkIdleState()

        XCTAssertEqual(service.autoStartedTask?.id, todayTask.id)
        XCTAssertTrue(engine.isRunning(todayTask))

        // App name keyword on project also matches even without window title match
        project.autoMatchKeyword = "After Effects"
        try context.save()
        currentDate = currentDate.addingTimeInterval(60)
        frontmostApp = ("After Effects", "com.adobe.AfterEffects")
        windowTitle = "Composition 1"
        service.checkIdleState()

        XCTAssertEqual(service.autoStartedTask?.id, todayTask.id)
        XCTAssertTrue(engine.isRunning(todayTask))
    }

    func testNotifyAndTapToStartAutoMatchedTask() throws {
        let engine = TimerEngine(
            modelContext: context,
            notificationService: NotificationService.shared,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate }
        )
        service.timerEngine = engine

        let task = try XCTUnwrap(engine.createTask(rawInput: "Client Reel"))
        task.autoMatchKeyword = "Client_Reel"
        try context.save()

        service.isWindowTitleTrackingEnabled = true
        service.isAutoLogMatchedTasksEnabled = true
        XCTAssertEqual(service.autoMatchMode, .askWithNotification)

        windowTitle = "After Effects — Client_Reel.aep"
        service.isEnabled = true

        // Does not notify immediately when the window is first opened
        XCTAssertEqual(service.autoMatchMinimumMinutes, 2)
        XCTAssertEqual(promptedTasks.count, 0)
        XCTAssertFalse(engine.isRunning(task))

        // Still below minimum dwell time (60s < 120s)
        currentDate = currentDate.addingTimeInterval(60)
        service.checkIdleState()
        XCTAssertEqual(promptedTasks.count, 0)

        // After staying in the matched window for the minimum limit (120s), prompts once
        currentDate = currentDate.addingTimeInterval(60)
        service.checkIdleState()
        XCTAssertEqual(promptedTasks.count, 1)
        XCTAssertEqual(promptedTasks.first?.taskID, task.id)
        XCTAssertFalse(engine.isRunning(task))

        // Polling again within cooldown does not spam notifications
        currentDate = currentDate.addingTimeInterval(10)
        service.checkIdleState()
        XCTAssertEqual(promptedTasks.count, 1)

        // Tapping notification starts live tracking on the task
        service.startAutoMatchedTaskFromNotification(taskID: task.id)
        XCTAssertTrue(engine.isRunning(task))
        XCTAssertEqual(service.autoStartedTask?.id, task.id)
    }

    func testWeeklyShippedSummaryAggregatesWeekTasksAndSessions() throws {
        let engine = TimerEngine(
            modelContext: context,
            notificationService: NotificationService.shared,
            userDefaults: defaults,
            dateProvider: { [unowned self] in self.currentDate }
        )
        let project = try XCTUnwrap(engine.createProject(name: "ZeroIn"))
        let task = try XCTUnwrap(engine.createTask(rawInput: "Ship v1.0.5", defaultProject: project))
        engine.addManualSession(to: task, startTime: currentDate.addingTimeInterval(-1800), endTime: currentDate)
        engine.toggleCompletion(for: task)

        let sessions = try context.fetch(FetchDescriptor<TimeSession>())
        let tasks = try context.fetch(FetchDescriptor<TaskItem>())
        let summary = WeeklyShippedSummary.build(weekAnchor: currentDate, tasks: tasks, sessions: sessions)

        XCTAssertEqual(summary.shippedTasks.count, 1)
        XCTAssertEqual(summary.totalDuration, 1800, accuracy: 0.1)
        XCTAssertEqual(summary.projectBreakdown.first?.name, "ZeroIn")
        XCTAssertTrue(summary.markdownDigest().contains("Ship v1.0.5"))
    }
}
