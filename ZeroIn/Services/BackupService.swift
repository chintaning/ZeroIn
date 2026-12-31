import Foundation
import SwiftData

@MainActor
final class BackupService {
    static let shared = BackupService()

    private let maxBackupFiles = 14
    private let fileManager = FileManager.default

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private var backupsDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("ZeroIn", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    func backupIfNeeded(container: ModelContainer, referenceDate: Date = .now) {
        guard !isRunningTests else { return }

        let directory = backupsDirectory
        let filename = backupFilename(for: referenceDate)
        let targetURL = directory.appendingPathComponent(filename)

        guard !fileManager.fileExists(atPath: targetURL.path) else { return }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let snapshot = try buildSnapshot(from: container.mainContext, generatedAt: referenceDate)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: targetURL, options: .atomic)
            pruneOldBackups(in: directory)
        } catch {
            // Backup failures should never block app launch.
        }
    }

    private func backupFilename(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "zeroin-backup-\(formatter.string(from: date)).json"
    }

    private func buildSnapshot(from context: ModelContext, generatedAt: Date) throws -> BackupSnapshot {
        let projects = try context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.sortOrder)]))
        let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
        let sessions = try context.fetch(FetchDescriptor<TimeSession>(sortBy: [SortDescriptor(\.startTime)]))

        return BackupSnapshot(
            schemaVersion: 1,
            generatedAt: generatedAt,
            projects: projects.map { project in
                ProjectRecord(
                    id: project.id,
                    name: project.name,
                    colorHex: project.colorHex,
                    iconName: project.iconName,
                    notes: project.notes,
                    isPinned: project.isPinned,
                    defaultPriorityRawValue: project.defaultPriorityRawValue,
                    autoMatchKeyword: project.autoMatchKeyword,
                    isArchived: project.isArchived,
                    createdAt: project.createdAt,
                    sortOrder: project.sortOrder
                )
            },
            tasks: tasks.map { task in
                TaskRecord(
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
                    isArchived: task.isArchived,
                    archivedAt: task.archivedAt,
                    restoredFromArchiveAt: task.restoredFromArchiveAt,
                    autoMatchKeyword: task.autoMatchKeyword,
                    estimatedMinutes: task.estimatedMinutes,
                    projectID: task.project?.id,
                    subtasks: task.sortedSubtasks.map { subtask in
                        SubtaskRecord(
                            id: subtask.id,
                            title: subtask.title,
                            isCompleted: subtask.isCompleted,
                            sortOrder: subtask.sortOrder,
                            createdAt: subtask.createdAt
                        )
                    }
                )
            },
            sessions: sessions.map { session in
                SessionRecord(
                    id: session.id,
                    startTime: session.startTime,
                    endTime: session.endTime,
                    duration: session.duration,
                    taskID: session.task?.id
                )
            }
        )
    }

    private func pruneOldBackups(in directory: URL) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        let backupFiles = urls
            .filter { $0.lastPathComponent.hasPrefix("zeroin-backup-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard backupFiles.count > maxBackupFiles else { return }
        for obsoleteURL in backupFiles.prefix(backupFiles.count - maxBackupFiles) {
            try? fileManager.removeItem(at: obsoleteURL)
        }
    }
}

private struct BackupSnapshot: Codable {
    let schemaVersion: Int
    let generatedAt: Date
    let projects: [ProjectRecord]
    let tasks: [TaskRecord]
    let sessions: [SessionRecord]
}

private struct ProjectRecord: Codable {
    let id: UUID
    let name: String
    let colorHex: String
    let iconName: String
    let notes: String
    let isPinned: Bool
    let defaultPriorityRawValue: Int
    let autoMatchKeyword: String
    let isArchived: Bool
    let createdAt: Date
    let sortOrder: Int
}

private struct TaskRecord: Codable {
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
    let isArchived: Bool
    let archivedAt: Date?
    let restoredFromArchiveAt: Date?
    let autoMatchKeyword: String
    let estimatedMinutes: Int
    let projectID: UUID?
    let subtasks: [SubtaskRecord]
}

private struct SubtaskRecord: Codable {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let sortOrder: Int
    let createdAt: Date
}

private struct SessionRecord: Codable {
    let id: UUID
    let startTime: Date
    let endTime: Date?
    let duration: TimeInterval
    let taskID: UUID?
}
