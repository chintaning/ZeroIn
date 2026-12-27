import Foundation
import SwiftData
import SwiftUI

enum TaskStatus: Int, Codable, CaseIterable, Identifiable, Sendable {
    case todo = 0
    case inProgress = 1
    case done = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .todo: return "To Do"
        case .inProgress: return "In Progress"
        case .done: return "Done"
        }
    }

    var symbolName: String {
        switch self {
        case .todo: return "circle"
        case .inProgress: return "bolt.circle.fill"
        case .done: return "checkmark.circle.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .todo: return .secondary
        case .inProgress: return .blue
        case .done: return .primary
        }
    }
}

enum TaskPriority: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case low = 1
    case medium = 2
    case high = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    var symbolName: String? {
        switch self {
        case .none: return nil
        case .low: return "arrow.down"
        case .medium: return "equal"
        case .high: return "exclamationmark"
        }
    }

    var tintColor: Color {
        switch self {
        case .none: return .secondary
        case .low: return .blue
        case .medium: return .orange
        case .high: return .red
        }
    }
}

@Model
final class TaskItem {
    var id: UUID
    var title: String
    var notes: String
    var isCompleted: Bool
    var completedAt: Date?
    var priorityRawValue: Int
    var statusRawValue: Int = 0
    var customStatusID: UUID? = nil
    var dueDate: Date?
    var isToday: Bool
    var sortOrder: Int
    var createdAt: Date
    var isArchived: Bool = false
    var archivedAt: Date? = nil
    var restoredFromArchiveAt: Date? = nil
    var autoMatchKeyword: String = ""
    var estimatedMinutes: Int = 0
    var project: Project?

    @Relationship(deleteRule: .cascade, inverse: \TimeSession.task)
    var sessions: [TimeSession] = []

    @Relationship(deleteRule: .cascade, inverse: \SubtaskItem.task)
    var subtasks: [SubtaskItem] = []

    init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        priority: TaskPriority = .none,
        status: TaskStatus? = nil,
        dueDate: Date? = nil,
        isToday: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = .now,
        isArchived: Bool = false,
        archivedAt: Date? = nil,
        restoredFromArchiveAt: Date? = nil,
        project: Project? = nil
    ) {
        let resolvedStatus = status ?? (isCompleted ? .done : .todo)
        self.id = id
        self.title = title
        self.notes = notes
        self.isCompleted = resolvedStatus == .done
        self.completedAt = resolvedStatus == .done ? (completedAt ?? .now) : nil
        self.priorityRawValue = priority.rawValue
        self.statusRawValue = resolvedStatus.rawValue
        self.dueDate = dueDate
        self.isToday = isToday
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.archivedAt = archivedAt
        self.restoredFromArchiveAt = restoredFromArchiveAt
        self.project = project
    }

    var status: TaskStatus {
        get {
            if isCompleted { return .done }
            let parsed = TaskStatus(rawValue: statusRawValue) ?? .todo
            return parsed == .done ? .todo : parsed
        }
        set {
            customStatusID = nil
            statusRawValue = newValue.rawValue
            if newValue == .done {
                if !isCompleted {
                    isCompleted = true
                    completedAt = completedAt ?? .now
                }
            } else {
                isCompleted = false
                completedAt = nil
            }
        }
    }

    var priority: TaskPriority {
        get { TaskPriority(rawValue: priorityRawValue) ?? .none }
        set { priorityRawValue = newValue.rawValue }
    }

    var autoMatchKeywords: [String] {
        autoMatchKeyword
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func matchesWindowTitle(_ title: String) -> Bool {
        guard !title.isEmpty else { return false }
        return autoMatchKeywords.contains { title.localizedCaseInsensitiveContains($0) }
    }

    func matchesContext(appName: String, windowTitle: String?) -> Bool {
        let context = [appName, windowTitle].compactMap { $0 }.joined(separator: " ")
        guard !context.isEmpty else { return false }
        return autoMatchKeywords.contains { context.localizedCaseInsensitiveContains($0) }
    }

    var isIncludedInToday: Bool {
        if isToday { return true }
        guard let dueDate else { return false }
        let endOfToday = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
        return dueDate < endOfToday
    }

    var activeSession: TimeSession? {
        sessions.first(where: { $0.isRunning })
    }

    var sortedSessions: [TimeSession] {
        sessions.sorted { $0.startTime > $1.startTime }
    }

    var sortedSubtasks: [SubtaskItem] {
        subtasks.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.createdAt < $1.createdAt
        }
    }

    var completedSubtasksCount: Int {
        subtasks.filter(\.isCompleted).count
    }

    var subtaskProgressLabel: String? {
        guard !subtasks.isEmpty else { return nil }
        return "\(completedSubtasksCount)/\(subtasks.count)"
    }

    func totalDuration(at referenceDate: Date = .now) -> TimeInterval {
        sessions.reduce(0) { $0 + $1.elapsedDuration(at: referenceDate) }
    }

    var latestActivityDateForArchive: Date {
        let latestSessionDate = sessions.compactMap { $0.endTime ?? $0.startTime }.max() ?? .distantPast
        return max(
            createdAt,
            completedAt ?? .distantPast,
            restoredFromArchiveAt ?? .distantPast,
            latestSessionDate
        )
    }

    func shouldAutoArchive(relativeTo now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard !isArchived, activeSession == nil else { return false }
        guard let cutoff = calendar.date(byAdding: .day, value: -30, to: now) else { return false }
        return latestActivityDateForArchive < cutoff
    }
}
