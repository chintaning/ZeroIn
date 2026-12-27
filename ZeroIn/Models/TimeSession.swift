import Foundation
import SwiftData

@Model
final class TimeSession {
    var id: UUID
    var startTime: Date
    var endTime: Date?
    var duration: TimeInterval
    var task: TaskItem?

    init(
        id: UUID = UUID(),
        startTime: Date = .now,
        endTime: Date? = nil,
        duration: TimeInterval = 0,
        task: TaskItem? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.duration = endTime != nil ? max(0, (endTime ?? startTime).timeIntervalSince(startTime)) : duration
        self.task = task
    }

    var isRunning: Bool {
        endTime == nil
    }

    func elapsedDuration(at referenceDate: Date = .now) -> TimeInterval {
        guard startTime <= referenceDate else { return 0 }
        if let endTime {
            let effectiveEnd = min(endTime, referenceDate)
            return max(0, min(duration, effectiveEnd.timeIntervalSince(startTime)))
        }
        return max(0, referenceDate.timeIntervalSince(startTime))
    }

    func close(at end: Date = .now) {
        let clampedEnd = max(startTime, end)
        endTime = clampedEnd
        duration = max(0, clampedEnd.timeIntervalSince(startTime))
    }

    func updateInterval(start: Date, end: Date) {
        let clampedEnd = max(start, end)
        startTime = start
        endTime = clampedEnd
        duration = max(0, clampedEnd.timeIntervalSince(start))
    }
}
