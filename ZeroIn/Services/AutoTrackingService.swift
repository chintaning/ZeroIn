import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Observation
import SwiftData

/// Represents how ZeroIn responds when an app/window matches a task.
enum AutoMatchMode: String, CaseIterable, Identifiable, Sendable {
    case askWithNotification = "Notify & Tap to Start"
    case autoStart = "Auto-Start Timer"

    var id: String { rawValue }
}

/// Represents the current state of automatic app tracking for UI badges.
enum AutoTrackingState: Equatable {
    case off
    case paused
    case idle
    case tracking(appName: String)
    case autoLoggingTask(taskTitle: String)
}

/// Automatically records which macOS app is active and for how long,
/// optionally reading window titles (via Accessibility) to log time directly to matching tasks.
@Observable
@MainActor
final class AutoTrackingService {
    private enum Key {
        static let isEnabled = "zeroin.autoTracking.isEnabled"
        static let idleLimitMinutes = "zeroin.autoTracking.idleLimitMinutes"
        static let isAssignToTaskEnabled = "zeroin.autoTracking.isAssignToTaskEnabled"
        static let isWindowTitleTrackingEnabled = "zeroin.autoTracking.isWindowTitleTrackingEnabled"
        static let isAutoLogMatchedTasksEnabled = "zeroin.autoTracking.isAutoLogMatchedTasksEnabled"
        static let autoMatchMode = "zeroin.autoTracking.autoMatchMode"
        static let autoMatchMinimumMinutes = "zeroin.autoTracking.autoMatchMinimumMinutes"
        static let excludedApps = "zeroin.autoTracking.excludedApps"
        static let lastHeartbeat = "zeroin.autoTracking.lastHeartbeat"
    }

    private let modelContext: ModelContext
    private let userDefaults: UserDefaults
    private let dateProvider: () -> Date
    private let idleSecondsProvider: () -> TimeInterval
    private let frontmostAppProvider: () -> (appName: String, bundleID: String)?
    private let windowTitleProvider: () -> String?
    private let matchPromptHandler: (TaskItem, String, String?) -> Void

    weak var timerEngine: TimerEngine?

    /// Cooldown map so we don't re-notify for the same task every second.
    private var lastPromptedTaskTimes: [UUID: Date] = [:]

    /// Current open app session in SwiftData (nil when off, paused, idle, excluded, or auto-logging a task).
    private(set) var activeSession: AppUsageSession?
    /// Task whose `TimerEngine` timer was started automatically via window-title matching.
    private(set) var autoStartedTask: TaskItem?
    /// Live clock updated every second while actively tracking so UI durations stay fresh.
    private(set) var currentTime: Date

    /// Master switch (OFF by default).
    var isEnabled: Bool {
        didSet {
            userDefaults.set(isEnabled, forKey: Key.isEnabled)
            if isEnabled {
                isManuallyPaused = false
                isIdlePaused = false
                isSystemPaused = false
                startMonitoring()
                beginSessionForFrontmostApp()
            } else {
                isManuallyPaused = false
                isIdlePaused = false
                isSystemPaused = false
                stopMonitoring()
                closeAllActiveSessions(at: dateProvider())
            }
        }
    }

    /// True when the user clicked the one-click Pause button in the menu bar.
    var isManuallyPaused: Bool = false {
        didSet {
            guard isEnabled else { return }
            if isManuallyPaused {
                closeAllActiveSessions(at: dateProvider())
            } else if !isIdlePaused && !isSystemPaused {
                beginSessionForFrontmostApp()
            }
        }
    }

    /// True when tracking paused automatically due to no keyboard/mouse input.
    private(set) var isIdlePaused: Bool = false
    /// True when tracking paused automatically due to Mac sleep or screen lock.
    private(set) var isSystemPaused: Bool = false

    /// Minutes of no input before closing the active session (default 5 minutes).
    var idleLimitMinutes: Int {
        didSet {
            let clamped = max(1, min(60, idleLimitMinutes))
            if clamped != idleLimitMinutes {
                idleLimitMinutes = clamped
                return
            }
            userDefaults.set(clamped, forKey: Key.idleLimitMinutes)
        }
    }

    /// Lets the user turn the "1-Click Assign to Task" feature on or off in Settings.
    var isAssignToTaskEnabled: Bool {
        didSet {
            userDefaults.set(isAssignToTaskEnabled, forKey: Key.isAssignToTaskEnabled)
        }
    }

    /// When enabled (and Accessibility permission is granted), records window titles too.
    var isWindowTitleTrackingEnabled: Bool {
        didSet {
            userDefaults.set(isWindowTitleTrackingEnabled, forKey: Key.isWindowTitleTrackingEnabled)
            refreshAccessibilityStatus()
        }
    }

    /// When enabled, window titles matching a task's keyword trigger task tracking/prompt.
    var isAutoLogMatchedTasksEnabled: Bool {
        didSet {
            userDefaults.set(isAutoLogMatchedTasksEnabled, forKey: Key.isAutoLogMatchedTasksEnabled)
            if !isAutoLogMatchedTasksEnabled {
                closeActiveAutoMatchedSession(at: dateProvider())
            }
        }
    }

    /// Whether matched tasks ask via notification ("Working on this?") or start immediately.
    var autoMatchMode: AutoMatchMode {
        didSet {
            userDefaults.set(autoMatchMode.rawValue, forKey: Key.autoMatchMode)
            if autoMatchMode != .askWithNotification {
                clearPendingAutoMatch()
            }
        }
    }

    /// Minimum continuous minutes in a matched window before sending the "Working on this?" notification.
    var autoMatchMinimumMinutes: Int {
        didSet {
            let clamped = max(1, min(30, autoMatchMinimumMinutes))
            if autoMatchMinimumMinutes != clamped {
                autoMatchMinimumMinutes = clamped
            }
            userDefaults.set(clamped, forKey: Key.autoMatchMinimumMinutes)
        }
    }

    private var pendingMatchTaskID: UUID?
    private var pendingMatchStartTime: Date?

    /// Cached Accessibility trust state so Settings UI updates cleanly.
    private(set) var hasAccessibilityPermission: Bool = AXIsProcessTrusted()

    /// Map of `[bundleID: appName]` for apps the user chose not to track.
    private(set) var excludedApps: [String: String] {
        didSet {
            userDefaults.set(excludedApps, forKey: Key.excludedApps)
        }
    }

    private var tickTimer: Timer?
    private var appActivateObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var screenLockObserver: NSObjectProtocol?
    private var screenUnlockObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    init(
        modelContext: ModelContext,
        userDefaults: UserDefaults = .standard,
        timerEngine: TimerEngine? = nil,
        dateProvider: @escaping () -> Date = { .now },
        idleSecondsProvider: @escaping () -> TimeInterval = {
            AutoTrackingService.systemIdleSeconds()
        },
        frontmostAppProvider: @escaping () -> (appName: String, bundleID: String)? = {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  let bundleID = app.bundleIdentifier else {
                return nil
            }
            let name = app.localizedName ?? bundleID
            return (name, bundleID)
        },
        windowTitleProvider: (() -> String?)? = nil,
        matchPromptHandler: ((TaskItem, String, String?) -> Void)? = nil
    ) {
        self.modelContext = modelContext
        self.userDefaults = userDefaults
        self.timerEngine = timerEngine
        self.dateProvider = dateProvider
        self.idleSecondsProvider = idleSecondsProvider
        self.frontmostAppProvider = frontmostAppProvider
        self.windowTitleProvider = windowTitleProvider ?? {
            AutoTrackingService.frontmostWindowTitle()
        }
        self.matchPromptHandler = matchPromptHandler ?? { task, appName, windowTitle in
            NotificationService.shared.sendAutoMatchPrompt(
                taskID: task.id,
                taskTitle: task.title,
                appName: appName,
                windowTitle: windowTitle
            )
        }
        self.currentTime = dateProvider()

        self.isEnabled = userDefaults.bool(forKey: Key.isEnabled)
        let savedIdle = userDefaults.integer(forKey: Key.idleLimitMinutes)
        self.idleLimitMinutes = savedIdle > 0 ? max(1, min(60, savedIdle)) : 5
        if userDefaults.object(forKey: Key.isAssignToTaskEnabled) == nil {
            self.isAssignToTaskEnabled = true
        } else {
            self.isAssignToTaskEnabled = userDefaults.bool(forKey: Key.isAssignToTaskEnabled)
        }
        self.isWindowTitleTrackingEnabled = userDefaults.bool(forKey: Key.isWindowTitleTrackingEnabled)
        if userDefaults.object(forKey: Key.isAutoLogMatchedTasksEnabled) == nil {
            self.isAutoLogMatchedTasksEnabled = true
        } else {
            self.isAutoLogMatchedTasksEnabled = userDefaults.bool(forKey: Key.isAutoLogMatchedTasksEnabled)
        }
        let savedMode = userDefaults.string(forKey: Key.autoMatchMode) ?? AutoMatchMode.askWithNotification.rawValue
        self.autoMatchMode = AutoMatchMode(rawValue: savedMode) ?? .askWithNotification
        let savedMinMinutes = userDefaults.integer(forKey: Key.autoMatchMinimumMinutes)
        self.autoMatchMinimumMinutes = savedMinMinutes > 0 ? max(1, min(30, savedMinMinutes)) : 2
        self.excludedApps = (userDefaults.dictionary(forKey: Key.excludedApps) as? [String: String]) ?? [:]
    }

    var state: AutoTrackingState {
        guard isEnabled else { return .off }
        if isManuallyPaused || isSystemPaused { return .paused }
        if isIdlePaused { return .idle }
        if let task = autoStartedTask { return .autoLoggingTask(taskTitle: task.title) }
        if let activeSession { return .tracking(appName: activeSession.appName) }
        return .paused
    }

    var isActivelyRecording: Bool {
        isEnabled && !isManuallyPaused && !isIdlePaused && !isSystemPaused && (activeSession != nil || autoStartedTask != nil)
    }

    func refreshAccessibilityStatus() {
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        hasAccessibilityPermission = trusted
        if !trusted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Call once on app launch to close any sessions left open if ZeroIn quit unexpectedly,
    /// and start monitoring if Auto Tracking is enabled.
    func startIfEnabled() {
        recoverOrphanSessionsIfNeeded()
        if isEnabled {
            startMonitoring()
            beginSessionForFrontmostApp()
        }
    }

    func togglePause() {
        guard isEnabled else { return }
        isManuallyPaused.toggle()
    }

    func isExcluded(bundleID: String) -> Bool {
        excludedApps[bundleID] != nil
    }

    func excludeApp(bundleID: String, appName: String) {
        excludedApps[bundleID] = appName
        if activeSession?.bundleID == bundleID {
            closeActiveSession(at: dateProvider())
        }
    }

    func includeApp(bundleID: String) {
        excludedApps.removeValue(forKey: bundleID)
        if isEnabled && !isManuallyPaused && !isIdlePaused && !isSystemPaused {
            if activeSession == nil, let front = frontmostAppProvider(), front.bundleID == bundleID {
                handleAppActivated(appName: front.appName, bundleID: front.bundleID)
            }
        }
    }

    /// Closes any leftover open `AppUsageSession` from a previous app run.
    func recoverOrphanSessionsIfNeeded() {
        let descriptor = FetchDescriptor<AppUsageSession>(
            predicate: #Predicate { $0.endTime == nil }
        )
        guard let orphans = try? modelContext.fetch(descriptor), !orphans.isEmpty else {
            return
        }

        let heartbeatTimestamp = userDefaults.double(forKey: Key.lastHeartbeat)
        let heartbeatDate = heartbeatTimestamp > 0
            ? Date(timeIntervalSince1970: heartbeatTimestamp)
            : dateProvider()

        for session in orphans {
            session.endTime = max(session.startTime, heartbeatDate)
        }
        saveContext()
    }

    /// Called when the user switches to a different app (or when tracking starts).
    func handleAppActivated(appName: String, bundleID: String) {
        guard isEnabled, !isManuallyPaused, !isIdlePaused, !isSystemPaused else { return }

        let now = dateProvider()
        currentTime = now
        evaluateContext(appName: appName, bundleID: bundleID, at: now)
    }

    /// Checks keyboard/mouse idle time, refreshes window-title tracking/task matching,
    /// closes the active session at the last input time if idle, and resumes when input returns.
    func checkIdleState() {
        guard isEnabled, !isManuallyPaused, !isSystemPaused else { return }

        let now = dateProvider()
        currentTime = now
        let idleSeconds = idleSecondsProvider()
        let threshold = TimeInterval(idleLimitMinutes * 60)

        if !isIdlePaused {
            if idleSeconds >= threshold {
                // End the session at the last time the user actually touched the keyboard or mouse.
                let lastInputTime = now.addingTimeInterval(-idleSeconds)
                closeAllActiveSessions(at: lastInputTime)
                isIdlePaused = true
            } else {
                if isWindowTitleTrackingEnabled, let front = frontmostAppProvider() {
                    evaluateContext(appName: front.appName, bundleID: front.bundleID, at: now)
                }
                if activeSession != nil || autoStartedTask != nil {
                    saveHeartbeat(now)
                }
            }
        } else {
            // Resume automatically as soon as input returns.
            if idleSeconds < min(5, threshold) {
                isIdlePaused = false
                beginSessionForFrontmostApp()
            }
        }
    }

    func handleSystemSleepOrLock() {
        guard isEnabled else { return }
        isSystemPaused = true
        closeAllActiveSessions(at: dateProvider())
    }

    func handleSystemUnlock() {
        guard isEnabled else { return }
        isSystemPaused = false
        isIdlePaused = false
        if !isManuallyPaused {
            beginSessionForFrontmostApp()
        }
    }

    func handleAppWillTerminate() {
        closeAllActiveSessions(at: dateProvider())
        stopMonitoring()
    }

    func deleteSession(_ session: AppUsageSession) {
        if activeSession?.id == session.id {
            activeSession = nil
        }
        modelContext.delete(session)
        saveContext()
    }

    func deleteAllSessions(on day: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        let descriptor = FetchDescriptor<AppUsageSession>(
            predicate: #Predicate { $0.startTime >= start && $0.startTime < end }
        )
        guard let sessions = try? modelContext.fetch(descriptor) else { return }
        for session in sessions {
            if activeSession?.id == session.id {
                activeSession = nil
            }
            modelContext.delete(session)
        }
        saveContext()
    }

    /// Converts an automatic app session into a manual `TimeSession` on `task`,
    /// and marks the app session as assigned so it isn't double-counted.
    /// If the session is currently running, it splits at `now` and continues tracking in a new session.
    func assignSession(_ appSession: AppUsageSession, to task: TaskItem, timerEngine: TimerEngine) {
        guard isAssignToTaskEnabled, !appSession.isAssigned else { return }
        let now = dateProvider()
        let wasRunning = appSession.isRunning && activeSession?.id == appSession.id
        let effectiveEnd = appSession.endTime ?? now
        guard effectiveEnd > appSession.startTime else { return }

        if wasRunning {
            appSession.endTime = effectiveEnd
        }

        timerEngine.addManualSession(to: task, startTime: appSession.startTime, endTime: effectiveEnd)
        appSession.assignedTaskID = task.id

        if wasRunning {
            let continuation = AppUsageSession(
                appName: appSession.appName,
                bundleID: appSession.bundleID,
                startTime: effectiveEnd,
                endTime: nil
            )
            modelContext.insert(continuation)
            activeSession = continuation
            saveHeartbeat(effectiveEnd)
        }

        saveContext()
    }

    static let minimumSessionDuration: TimeInterval = 60

    /// Returns the active session (if >= 60s) or the most recent unassigned session from today (>= 60s).
    func latestAssignableSession() -> AppUsageSession? {
        let now = dateProvider()
        if let active = activeSession, !active.isAssigned, active.elapsedDuration(at: now) >= Self.minimumSessionDuration {
            return active
        }
        let startOfToday = Calendar.current.startOfDay(for: now)
        let descriptor = FetchDescriptor<AppUsageSession>(
            predicate: #Predicate { $0.startTime >= startOfToday && $0.assignedTaskID == nil },
            sortBy: [SortDescriptor(\.startTime, order: .reverse)]
        )
        let recent = (try? modelContext.fetch(descriptor)) ?? []
        return recent.first(where: { $0.elapsedDuration(at: now) >= Self.minimumSessionDuration })
    }

    // MARK: - Private Helpers

    private static func systemIdleSeconds() -> TimeInterval {
        // UInt32.max (~0) corresponds to CoreGraphics' kCGAnyInputEventType (mouse, trackpad, or keyboard).
        if let anyInput = CGEventType(rawValue: UInt32.max) {
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        }
        return min(
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        )
    }

    private static func frontmostWindowTitle() -> String? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWindow: CFTypeRef?
        let windowResult = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        guard windowResult == .success, let windowElement = focusedWindow else {
            return nil
        }
        var titleValue: CFTypeRef?
        let titleResult = AXUIElementCopyAttributeValue(windowElement as! AXUIElement, kAXTitleAttribute as CFString, &titleValue)
        guard titleResult == .success, let title = titleValue as? String else {
            return nil
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func evaluateContext(appName: String, bundleID: String, at now: Date) {
        if isExcluded(bundleID: bundleID) {
            closeAllActiveSessions(at: now)
            return
        }

        let windowTitle = isWindowTitleTrackingEnabled ? windowTitleProvider() : nil

        // 1. Check if the app/window context matches any task or project rule.
        if isWindowTitleTrackingEnabled,
           isAutoLogMatchedTasksEnabled,
           let matchedTask = findMatchingTask(appName: appName, windowTitle: windowTitle) {
            if autoStartedTask?.id == matchedTask.id || timerEngine?.isRunning(matchedTask) == true {
                return
            }

            switch autoMatchMode {
            case .autoStart:
                let minSeconds = TimeInterval(autoMatchMinimumMinutes * 60)
                if pendingMatchTaskID == matchedTask.id, let start = pendingMatchStartTime {
                    if now.timeIntervalSince(start) >= minSeconds {
                        clearPendingAutoMatch()
                        closeActiveSession(at: now)
                        closeActiveAutoMatchedSession(at: now)
                        timerEngine?.play(task: matchedTask)
                        autoStartedTask = matchedTask
                        saveHeartbeat(now)
                        return
                    }
                } else {
                    pendingMatchTaskID = matchedTask.id
                    pendingMatchStartTime = now
                }

            case .askWithNotification:
                let lastPrompt = lastPromptedTaskTimes[matchedTask.id] ?? .distantPast
                if now.timeIntervalSince(lastPrompt) >= 20 * 60 {
                    let minSeconds = TimeInterval(autoMatchMinimumMinutes * 60)
                    if pendingMatchTaskID == matchedTask.id, let start = pendingMatchStartTime {
                        if now.timeIntervalSince(start) >= minSeconds {
                            lastPromptedTaskTimes[matchedTask.id] = now
                            clearPendingAutoMatch()
                            matchPromptHandler(matchedTask, appName, windowTitle)
                        }
                    } else {
                        pendingMatchTaskID = matchedTask.id
                        pendingMatchStartTime = now
                    }
                } else {
                    clearPendingAutoMatch()
                }
            }
        } else {
            clearPendingAutoMatch()
        }

        // 2. Otherwise fall back to normal app-level session tracking (with optional window title).
        if autoMatchMode == .autoStart {
            closeActiveAutoMatchedSession(at: now)
        }

        if let activeSession,
           activeSession.bundleID == bundleID,
           activeSession.windowTitle == windowTitle {
            return
        }

        closeActiveSession(at: now)

        let newSession = AppUsageSession(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            startTime: now,
            endTime: nil
        )
        modelContext.insert(newSession)
        activeSession = newSession
        saveHeartbeat(now)
        saveContext()
    }

    /// Matches active tasks using 4-tier priority:
    /// 1) Task's explicit Auto-Match keywords (against app name + window title)
    /// 2) Project's explicit Auto-Match keywords (against app name + window title)
    /// 3) Task title (>= 4 chars) appearing inside the window title
    /// 4) Project name (>= 3 chars) appearing inside the window title
    private func findMatchingTask(appName: String, windowTitle: String?) -> TaskItem? {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate { !$0.isCompleted && !$0.isArchived },
            sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]
        )
        let tasks = (try? modelContext.fetch(descriptor)) ?? []
        let prioritizedTasks = tasks.sorted { lhs, rhs in
            if lhs.isToday != rhs.isToday { return lhs.isToday }
            let lInProgress = lhs.status == .inProgress
            let rInProgress = rhs.status == .inProgress
            if lInProgress != rInProgress { return lInProgress }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }

        // 1. Explicit task keyword (matches app name or window title)
        if let match = prioritizedTasks.first(where: { $0.matchesContext(appName: appName, windowTitle: windowTitle) }) {
            return match
        }

        // 2. Explicit project keyword (matches app name or window title)
        if let match = prioritizedTasks.first(where: {
            $0.project?.matchesContext(appName: appName, windowTitle: windowTitle) == true
        }) {
            return match
        }

        guard let title = windowTitle, !title.isEmpty else { return nil }

        // 3. Task title in window title
        if let match = prioritizedTasks.first(where: {
            let trimmed = $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 4 && title.localizedCaseInsensitiveContains(trimmed)
        }) {
            return match
        }

        // 4. Project name in window title
        if let match = prioritizedTasks.first(where: {
            guard let projectName = $0.project?.name.trimmingCharacters(in: .whitespacesAndNewlines),
                  projectName.count >= 3 else {
                return false
            }
            return title.localizedCaseInsensitiveContains(projectName)
        }) {
            return match
        }

        return nil
    }

    func startAutoMatchedTaskFromNotification(taskID: UUID) {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate { $0.id == taskID && !$0.isArchived }
        )
        guard let task = (try? modelContext.fetch(descriptor))?.first else { return }
        let now = dateProvider()
        closeActiveSession(at: now)
        closeActiveAutoMatchedSession(at: now)
        if timerEngine?.isRunning(task) != true {
            timerEngine?.play(task: task)
        }
        autoStartedTask = task
        saveHeartbeat(now)
    }

    private func closeAllActiveSessions(at endTime: Date) {
        clearPendingAutoMatch()
        closeActiveSession(at: endTime)
        closeActiveAutoMatchedSession(at: endTime)
    }

    private func clearPendingAutoMatch() {
        pendingMatchTaskID = nil
        pendingMatchStartTime = nil
    }

    private func closeActiveAutoMatchedSession(at endTime: Date) {
        guard let task = autoStartedTask else { return }
        if timerEngine?.isRunning(task) == true {
            timerEngine?.pause(task: task)
        }
        autoStartedTask = nil
    }

    private func beginSessionForFrontmostApp() {
        guard let front = frontmostAppProvider() else { return }
        handleAppActivated(appName: front.appName, bundleID: front.bundleID)
    }

    private func closeActiveSession(at endTime: Date) {
        guard let session = activeSession else { return }
        let safeEnd = max(session.startTime, endTime)
        if safeEnd.timeIntervalSince(session.startTime) < Self.minimumSessionDuration {
            // Discard brief (<60s) micro sessions and app-switch flickers.
            modelContext.delete(session)
        } else {
            session.endTime = safeEnd
        }
        activeSession = nil
        saveContext()
    }

    private func saveHeartbeat(_ date: Date) {
        userDefaults.set(date.timeIntervalSince1970, forKey: Key.lastHeartbeat)
    }

    private func saveContext() {
        do {
            try modelContext.save()
        } catch {
            assertionFailure("AutoTrackingService failed to save context: \(error)")
        }
    }

    private func startMonitoring() {
        stopMonitoring()

        let wsCenter = NSWorkspace.shared.notificationCenter
        appActivateObserver = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else {
                return
            }
            let name = app.localizedName ?? bundleID
            Task { @MainActor [weak self] in
                self?.handleAppActivated(appName: name, bundleID: bundleID)
            }
        }

        sleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrLock()
            }
        }

        let distCenter = DistributedNotificationCenter.default()
        screenLockObserver = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrLock()
            }
        }

        screenUnlockObserver = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemUnlock()
            }
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppWillTerminate()
            }
        }

        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkIdleState()
            }
        }
    }

    private func stopMonitoring() {
        tickTimer?.invalidate()
        tickTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        if let appActivateObserver {
            wsCenter.removeObserver(appActivateObserver)
            self.appActivateObserver = nil
        }
        if let sleepObserver {
            wsCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }

        let distCenter = DistributedNotificationCenter.default()
        if let screenLockObserver {
            distCenter.removeObserver(screenLockObserver)
            self.screenLockObserver = nil
        }
        if let screenUnlockObserver {
            distCenter.removeObserver(screenUnlockObserver)
            self.screenUnlockObserver = nil
        }
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
    }
}
