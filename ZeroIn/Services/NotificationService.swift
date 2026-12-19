import AppKit
import Foundation
import Observation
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
    }

    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private let userDefaults: UserDefaults
    private var hasRequestedAuthorization = false

    private nonisolated static let identifierPrefix = "zeroin.milestone."
    private nonisolated static let pomodoroPrefix = "zeroin.pomodoro."

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if userDefaults.string(forKey: SettingsKey.scheduleMode) == nil {
            userDefaults.set(MilestoneScheduleMode.every30Minutes.rawValue, forKey: SettingsKey.scheduleMode)
        }
        if userDefaults.integer(forKey: SettingsKey.customMinutes) == 0 {
            userDefaults.set(45, forKey: SettingsKey.customMinutes)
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
        cancelMilestones()

        guard isAppBundle else { return }
        let intervals = currentMode.milestoneIntervals(customMinutes: customMinutes)
        guard !intervals.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        let cleanedTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanedTitle.isEmpty ? "Current Task" : cleanedTitle

        for (index, seconds) in intervals.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "ZeroIn · \(formatMilestoneTitle(seconds))"
            content.body = "You've been focused on \"\(displayTitle)\" for \(TimeFormatting.formatCompact(seconds))."
            content.sound = .default

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            let identifier = "\(Self.identifierPrefix)\(sessionID.uuidString).\(index)"
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            center.add(request)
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

    func cancelMilestones() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        Task {
            let requests = await center.pendingNotificationRequests()
            let ids = requests
                .map(\.identifier)
                .filter { $0.hasPrefix(Self.identifierPrefix) || $0.hasPrefix(Self.pomodoroPrefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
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
