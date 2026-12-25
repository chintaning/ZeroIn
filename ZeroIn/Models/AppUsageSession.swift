import Foundation
import SwiftData

/// Stores one automatic app-usage session recorded by ZeroIn.
/// Kept completely separate from manual `TimeSession` entries so nothing is double-counted.
@Model
final class AppUsageSession {
    var id: UUID
    var appName: String
    var bundleID: String
    var windowTitle: String? = nil
    var startTime: Date
    var endTime: Date?
    /// Set when the user converts this automatic session into a manual task session via 1-click assign.
    var assignedTaskID: UUID? = nil

    init(
        id: UUID = UUID(),
        appName: String,
        bundleID: String,
        windowTitle: String? = nil,
        startTime: Date = .now,
        endTime: Date? = nil,
        assignedTaskID: UUID? = nil
    ) {
        self.id = id
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.startTime = startTime
        self.endTime = endTime
        self.assignedTaskID = assignedTaskID
    }

    /// True while this app session is still open and actively recording.
    var isRunning: Bool {
        endTime == nil
    }

    /// True if the user already assigned this session to a task.
    var isAssigned: Bool {
        assignedTaskID != nil
    }

    /// Returns how long this session lasted up to `referenceDate` (or `endTime` once closed).
    func elapsedDuration(at referenceDate: Date = .now) -> TimeInterval {
        let effectiveEnd = endTime ?? referenceDate
        return max(0, effectiveEnd.timeIntervalSince(startTime))
    }
}
