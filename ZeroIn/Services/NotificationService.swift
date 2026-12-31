import AppKit
import Foundation
import Observation
import SwiftData
@preconcurrency import UserNotifications

enum MilestoneScheduleMode: String, CaseIterable, Identifiable, Sendable {
    case off
    case every30Minutes
    case every1Hour
    case thirtyAndOneHour
    case customMinutes

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off:
            return "Off"
        case .every30Minutes:
            return "Every 30 minutes"
        case .every1Hour:
            return "Every 1 hour"
        case .thirtyAndOneHour:
            return "At 30m and 1h (once each)"
        case .customMinutes:
            return "Custom interval"
        }
    }

    /// Returns upcoming milestone offsets (in seconds) relative to the start of a session.
    func milestoneIntervals(customMinutes: Int) -> [TimeInterval] {
        switch self {
        case .off:
            return []
        case .every30Minutes:
            return (1...16).map { TimeInterval($0 * 30 * 60) } // up to 8 hours
        case .every1Hour:
            return (1...12).map { TimeInterval($0 * 60 * 60) } // up to 12 hours
        case .thirtyAndOneHour:
            return [30 * 60, 60 * 60]
        case .customMinutes:
            let mins = max(1, min(customMinutes, 240))
            return (1...12).map { TimeInterval($0 * mins * 60) }
        }
    }
}

@MainActor
protocol MilestoneScheduling: AnyObject {
    func requestAuthorizationIfNeeded()
    func scheduleMilestones(for taskTitle: String, sessionID: UUID)
    func schedulePomodoroCompletion(for taskTitle: String, sessionID: UUID, durationMinutes: Int)
    func cancelMilestones()
}

@Observable
@MainActor
final class NotificationService: MilestoneScheduling {
    static let shared = NotificationService()

    enum SettingsKey {
        static let scheduleMode = "zeroin.milestone.mode"
        static let customMinutes = "zeroin.milestone.customMinutes"
        static let morningDigestEnabled = "zeroin.morningDigest.enabled"
        static let morningDigestHour = "zeroin.morningDigest.hour"
        static let morningDigestMinute = "zeroin.morningDigest.minute"
        static let timeBlockReminderEnabled = "zeroin.timeblock.enabled"
        static let timeBlockReminderMinutes = "zeroin.timeblock.leadMinutes"
    }

    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private let userDefaults: UserDefaults
    private var hasRequestedAuthorization = false
    private var modelSaveObserver: NSObjectProtocol?
    private var digestRefreshTask: Task<Void, Never>?
    private var milestoneScheduleTask: Task<Void, Never>?
    private var digestScheduleTask: Task<Void, Never>?
    private var timeBlockScheduleTask: Task<Void, Never>?

    private nonisolated static let identifierPrefix = "zeroin.milestone."
    private nonisolated static let pomodoroPrefix = "zeroin.pomodoro."
    private nonisolated static let morningDigestPrefix = "zeroin.morningDigest."
    private nonisolated static let timeBlockPrefix = "zeroin.timeblock."
    nonisolated static let autoMatchCategoryIdentifier = "zeroin.autoMatchPrompt"
    nonisolated static let autoMatchStartActionIdentifier = "zeroin.autoMatch.startTask"
    nonisolated static let timeBlockCategoryIdentifier = "zeroin.timeblockPrompt"
    nonisolated static let timeBlockStartActionIdentifier = "zeroin.timeblock.startTask"
    nonisolated static let timeBlockSnoozeActionIdentifier = "zeroin.timeblock.snooze5m"

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private var isAppBundle: Bool {
        !isRunningTests && Bundle.main.bundleURL.pathExtension == "app"
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if userDefaults.string(forKey: SettingsKey.scheduleMode) == nil {
            userDefaults.set(MilestoneScheduleMode.every30Minutes.rawValue, forKey: SettingsKey.scheduleMode)
        }
        if userDefaults.integer(forKey: SettingsKey.customMinutes) == 0 {
            userDefaults.set(45, forKey: SettingsKey.customMinutes)
        }
        if userDefaults.object(forKey: SettingsKey.morningDigestEnabled) == nil {
            userDefaults.set(true, forKey: SettingsKey.morningDigestEnabled)
        }
        if userDefaults.object(forKey: SettingsKey.morningDigestHour) == nil {
            userDefaults.set(9, forKey: SettingsKey.morningDigestHour)
        }
        if userDefaults.object(forKey: SettingsKey.morningDigestMinute) == nil {
            userDefaults.set(0, forKey: SettingsKey.morningDigestMinute)
        }
        if userDefaults.object(forKey: SettingsKey.timeBlockReminderEnabled) == nil {
            userDefaults.set(true, forKey: SettingsKey.timeBlockReminderEnabled)
        }
        if userDefaults.object(forKey: SettingsKey.timeBlockReminderMinutes) == nil {
            userDefaults.set(10, forKey: SettingsKey.timeBlockReminderMinutes)
        }
    }

    var timeBlockReminderEnabled: Bool {
        get { userDefaults.bool(forKey: SettingsKey.timeBlockReminderEnabled) }
        set { userDefaults.set(newValue, forKey: SettingsKey.timeBlockReminderEnabled) }
    }

    var timeBlockReminderMinutes: Int {
        get {
            let value = userDefaults.integer(forKey: SettingsKey.timeBlockReminderMinutes)
            return value > 0 ? min(120, value) : 10
        }
        set {
            userDefaults.set(max(1, min(120, newValue)), forKey: SettingsKey.timeBlockReminderMinutes)
        }
    }

    var morningDigestEnabled: Bool {
        get { userDefaults.bool(forKey: SettingsKey.morningDigestEnabled) }
        set { userDefaults.set(newValue, forKey: SettingsKey.morningDigestEnabled) }
    }

    var morningDigestHour: Int {
        get {
            let value = userDefaults.integer(forKey: SettingsKey.morningDigestHour)
            return (0...23).contains(value) ? value : 9
        }
        set {
            userDefaults.set(max(0, min(23, newValue)), forKey: SettingsKey.morningDigestHour)
        }
    }

    var morningDigestMinute: Int {
        get {
            let value = userDefaults.integer(forKey: SettingsKey.morningDigestMinute)
            return (0...59).contains(value) ? value : 0
        }
        set {
            userDefaults.set(max(0, min(59, newValue)), forKey: SettingsKey.morningDigestMinute)
        }
    }

    var currentMode: MilestoneScheduleMode {
        let raw = userDefaults.string(forKey: SettingsKey.scheduleMode) ?? MilestoneScheduleMode.every30Minutes.rawValue
        return MilestoneScheduleMode(rawValue: raw) ?? .every30Minutes
    }

    var customMinutes: Int {
        let stored = userDefaults.integer(forKey: SettingsKey.customMinutes)
        return stored > 0 ? stored : 45
    }

    func refreshAuthorizationStatus() async {
        guard isAppBundle else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorizationIfNeeded() {
        guard isAppBundle, !hasRequestedAuthorization else { return }
        hasRequestedAuthorization = true

        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            authorizationStatus = settings.authorizationStatus

            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                let updated = await center.notificationSettings()
                authorizationStatus = updated.authorizationStatus
            }
        }
    }

    func scheduleMilestones(for taskTitle: String, sessionID: UUID) {
        guard isAppBundle else { return }

        let intervals = currentMode.milestoneIntervals(customMinutes: customMinutes)
        let cleanedTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanedTitle.isEmpty ? "Current Task" : cleanedTitle

        let newRequests: [UNNotificationRequest] = intervals.enumerated().map { index, seconds in
            let content = UNMutableNotificationContent()
            content.title = "ZeroIn · \(formatMilestoneTitle(seconds))"
            content.body = "You've been focused on \"\(displayTitle)\" for \(TimeFormatting.formatCompact(seconds))."
            content.sound = .default

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            let identifier = "\(Self.identifierPrefix)\(sessionID.uuidString).\(index)"
            return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        }

        let previousTask = milestoneScheduleTask
        milestoneScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let oldIDs = pending
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.identifierPrefix) || $0.hasPrefix(Self.pomodoroPrefix) }
            if !oldIDs.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            }
            for request in newRequests {
                try? await center.add(request)
            }
        }
    }

    func schedulePomodoroCompletion(for taskTitle: String, sessionID: UUID, durationMinutes: Int) {
        guard isAppBundle else { return }
        let seconds = TimeInterval(max(1, durationMinutes) * 60)
        let center = UNUserNotificationCenter.current()
        let cleanedTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanedTitle.isEmpty ? "Current Task" : cleanedTitle

        let content = UNMutableNotificationContent()
        content.title = "ZeroIn · Pomodoro Complete"
        content.body = "Nice work! You finished your \(durationMinutes)m sprint on \"\(displayTitle)\"."
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        let identifier = "\(Self.pomodoroPrefix)\(sessionID.uuidString)"
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    func registerNotificationCategories() {
        guard isAppBundle else { return }
        let startAction = UNNotificationAction(
            identifier: Self.autoMatchStartActionIdentifier,
            title: "Start Timer",
            options: []
        )
        let autoMatchCategory = UNNotificationCategory(
            identifier: Self.autoMatchCategoryIdentifier,
            actions: [startAction],
            intentIdentifiers: [],
            options: []
        )
        let blockStartAction = UNNotificationAction(
            identifier: Self.timeBlockStartActionIdentifier,
            title: "Start Timer",
            options: []
        )
        let blockSnoozeAction = UNNotificationAction(
            identifier: Self.timeBlockSnoozeActionIdentifier,
            title: "Snooze 5m",
            options: []
        )
        let timeBlockCategory = UNNotificationCategory(
            identifier: Self.timeBlockCategoryIdentifier,
            actions: [blockStartAction, blockSnoozeAction],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([autoMatchCategory, timeBlockCategory])
    }

    func snoozeTimeBlockReminder(taskID: UUID, taskTitle: String, minutes: Int = 5) {
        guard isAppBundle else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "Upcoming Block · \(taskTitle)"
        content.body = "Snoozed reminder — ready to start?"
        content.sound = .default
        content.userInfo = ["taskID": taskID.uuidString, "taskTitle": taskTitle]
        content.categoryIdentifier = Self.timeBlockCategoryIdentifier

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(1, minutes) * 60), repeats: false)
        let request = UNNotificationRequest(
            identifier: "\(Self.timeBlockPrefix)snooze.\(taskID.uuidString)",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request)
    }

    func sendAutoMatchPrompt(taskID: UUID, taskTitle: String, appName: String, windowTitle: String?) {
        guard isAppBundle else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "Working on \"\(taskTitle)\"?"
        if let windowTitle, !windowTitle.isEmpty {
            content.body = "\(appName) · \(windowTitle)\nTap to start live tracking."
        } else {
            content.body = "\(appName)\nTap to start live tracking."
        }
        content.userInfo = ["taskID": taskID.uuidString]
        content.categoryIdentifier = Self.autoMatchCategoryIdentifier
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "zeroin.automatch.\(taskID.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    func cancelMilestones() {
        guard isAppBundle else { return }
        let previousTask = milestoneScheduleTask
        milestoneScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            let ids = requests
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.identifierPrefix) || $0.hasPrefix(Self.pomodoroPrefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    func sendTestNotification() {
        guard isAppBundle else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let updated = await center.notificationSettings()
            authorizationStatus = updated.authorizationStatus
            guard updated.authorizationStatus == .authorized
                    || updated.authorizationStatus == .provisional else {
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "ZeroIn · Test Notification"
            content.body = "Notifications are enabled and working properly."
            content.sound = .default

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            let request = UNNotificationRequest(
                identifier: "zeroin.test.\(UUID().uuidString)",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }

    func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Morning Due-Today Digest

    func observeModelChanges(container: ModelContainer) {
        guard modelSaveObserver == nil else { return }
        modelSaveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.digestRefreshTask?.cancel()
                self.digestRefreshTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled, let self else { return }
                    self.refreshMorningDigest(using: container)
                    self.refreshTimeBlockReminders(using: container)
                }
            }
        }
    }

    func refreshTimeBlockReminders(using container: ModelContainer) {
        let now = Date.now
        let descriptor = FetchDescriptor<TimeSession>(
            predicate: #Predicate<TimeSession> { $0.startTime > now },
            sortBy: [SortDescriptor(\TimeSession.startTime)]
        )
        let sessions = (try? container.mainContext.fetch(descriptor)) ?? []
        scheduleTimeBlockReminders(sessions: sessions, now: now)
    }

    func scheduleTimeBlockReminders(
        sessions: [TimeSession],
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        guard isAppBundle else { return }
        guard timeBlockReminderEnabled else {
            cancelTimeBlockReminders()
            return
        }

        requestAuthorizationIfNeeded()

        let reminders = Self.upcomingTimeBlockReminders(
            sessions: sessions,
            leadMinutes: timeBlockReminderMinutes,
            now: now
        )

        var newRequests: [UNNotificationRequest] = []
        for item in reminders {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            if let taskID = item.taskID {
                content.userInfo = ["taskID": taskID.uuidString, "taskTitle": item.taskTitle]
            }
            content.categoryIdentifier = Self.timeBlockCategoryIdentifier

            let interval = max(1, item.fireDate.timeIntervalSince(now))
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let identifier = "\(Self.timeBlockPrefix)\(item.sessionID.uuidString)"
            newRequests.append(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }

        let previousTask = timeBlockScheduleTask
        timeBlockScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let oldIDs = pending
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.timeBlockPrefix) }
            if !oldIDs.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            }
            for request in newRequests {
                try? await center.add(request)
            }
        }
    }

    func cancelTimeBlockReminders() {
        guard isAppBundle else { return }
        let previousTask = timeBlockScheduleTask
        timeBlockScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            let ids = requests
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.timeBlockPrefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    static func upcomingTimeBlockReminders(
        sessions: [TimeSession],
        leadMinutes: Int,
        now: Date = .now,
        maxCount: Int = 32
    ) -> [(sessionID: UUID, taskID: UUID?, taskTitle: String, fireDate: Date, title: String, body: String)] {
        let clampedLead = max(1, min(120, leadMinutes))
        let leadSeconds = TimeInterval(clampedLead * 60)

        let upcoming = sessions
            .filter { session in
                guard session.startTime > now, let task = session.task else { return false }
                return !task.isCompleted && !task.isArchived
            }
            .sorted { $0.startTime < $1.startTime }
            .prefix(maxCount)

        return upcoming.map { session in
            let rawTitle = session.task?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let taskTitle = rawTitle.isEmpty ? "Scheduled Task" : rawTitle
            let startText = session.startTime.formatted(date: .omitted, time: .shortened)

            let leadFireDate = session.startTime.addingTimeInterval(-leadSeconds)
            let fireDate: Date
            let body: String
            if leadFireDate > now {
                fireDate = leadFireDate
                body = "Starts in \(clampedLead) min at \(startText)"
            } else {
                fireDate = now.addingTimeInterval(3)
                body = "Starts soon at \(startText)"
            }

            return (
                sessionID: session.id,
                taskID: session.task?.id,
                taskTitle: taskTitle,
                fireDate: fireDate,
                title: "Upcoming Block · \(taskTitle)",
                body: body
            )
        }
    }

    func refreshMorningDigest(using container: ModelContainer) {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { !$0.isCompleted && $0.dueDate != nil },
            sortBy: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)]
        )
        let tasks = (try? container.mainContext.fetch(descriptor)) ?? []
        scheduleMorningDigest(tasks: tasks)
    }

    func scheduleMorningDigest(tasks: [TaskItem], now: Date = .now, calendar: Calendar = .current) {
        guard isAppBundle else { return }
        guard morningDigestEnabled else {
            cancelMorningDigest()
            return
        }

        requestAuthorizationIfNeeded()

        let fireDates = Self.upcomingDigestFireDates(
            hour: morningDigestHour,
            minute: morningDigestMinute,
            daysAhead: 7,
            now: now,
            calendar: calendar
        )

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.dateFormat = "yyyy-MM-dd"

        var newRequests: [UNNotificationRequest] = []
        for fireDate in fireDates {
            guard let digest = Self.buildMorningDigestContent(tasks: tasks, on: fireDate, calendar: calendar) else {
                continue
            }

            let content = UNMutableNotificationContent()
            content.title = digest.title
            content.body = digest.body
            content.sound = .default

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier = "\(Self.morningDigestPrefix)\(dayFormatter.string(from: fireDate))"
            newRequests.append(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }

        let previousTask = digestScheduleTask
        digestScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let oldIDs = pending
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.morningDigestPrefix) }
            if !oldIDs.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            }
            for request in newRequests {
                try? await center.add(request)
            }
        }
    }

    func cancelMorningDigest() {
        guard isAppBundle else { return }
        let previousTask = digestScheduleTask
        digestScheduleTask = Task {
            await previousTask?.value
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            let ids = requests
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.morningDigestPrefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    static func upcomingDigestFireDates(
        hour: Int,
        minute: Int,
        daysAhead: Int = 7,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Date] {
        let startOfToday = calendar.startOfDay(for: now)
        let clampedHour = max(0, min(23, hour))
        let clampedMinute = max(0, min(59, minute))

        var dates: [Date] = []
        for offset in 0..<max(1, daysAhead) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                  let fireDate = calendar.date(bySettingHour: clampedHour, minute: clampedMinute, second: 0, of: day) else {
                continue
            }
            if fireDate > now {
                dates.append(fireDate)
            }
        }
        return dates
    }

    static func buildMorningDigestContent(
        tasks: [TaskItem],
        on targetDay: Date,
        calendar: Calendar = .current
    ) -> (title: String, body: String)? {
        let dueTasks = tasks.filter { task in
            guard !task.isCompleted, let dueDate = task.dueDate else { return false }
            return calendar.isDate(dueDate, inSameDayAs: targetDay)
        }
        guard !dueTasks.isEmpty else { return nil }

        let count = dueTasks.count
        let title = count == 1 ? "ZeroIn · 1 Task Due Today" : "ZeroIn · \(count) Tasks Due Today"

        let maxListed = 4
        let listedLines = dueTasks.prefix(maxListed).map { task -> String in
            let cleaned = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return "• \(cleaned.isEmpty ? "Untitled Task" : cleaned)"
        }

        let remaining = count - listedLines.count
        let bodyLines = remaining > 0 ? listedLines + ["+ \(remaining) more"] : listedLines
        return (title: title, body: bodyLines.joined(separator: "\n"))
    }

    private func formatMilestoneTitle(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(seconds / 60)
        if totalMinutes >= 60 && totalMinutes % 60 == 0 {
            let hours = totalMinutes / 60
            return hours == 1 ? "1 Hour Milestone" : "\(hours) Hours Milestone"
        }
        return "\(totalMinutes)m Focus Check-In"
    }
}
