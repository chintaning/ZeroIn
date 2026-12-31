import Foundation

enum ZeroInWidgetConstants {
    static let appGroupIdentifier = "group.com.zeroin.app"
    static let snapshotFilename = "widget-snapshot.json"
    static let urlScheme = "zeroin"

    static func snapshotURL() -> URL {
        let fm = FileManager.default
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return groupURL.appendingPathComponent(snapshotFilename)
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("ZeroIn", isDirectory: true)
            .appendingPathComponent(snapshotFilename)
    }

    static func commandURL(_ command: WidgetCommand) -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        switch command {
        case .openToday:
            components.host = "open-today"
        case .openInsights:
            components.host = "open-insights"
        case .newTask:
            components.host = "new-task"
        case .toggleActive:
            components.host = "toggle-active"
        case .toggleTask(let id):
            components.host = "toggle-task"
            components.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        case .completeTask(let id):
            components.host = "complete-task"
            components.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        case .openTask(let id):
            components.host = "open-task"
            components.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        }
        return components.url ?? URL(string: "zeroin://open-today")!
    }
}

enum WidgetCommand: Equatable, Sendable {
    case openToday
    case openInsights
    case newTask
    case toggleActive
    case toggleTask(UUID)
    case completeTask(UUID)
    case openTask(UUID)

    static func parse(url: URL) -> WidgetCommand? {
        guard url.scheme?.lowercased() == ZeroInWidgetConstants.urlScheme else { return nil }
        let host = (url.host ?? "").lowercased()
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let idValue = components?.queryItems?.first(where: { $0.name == "id" })?.value
        let parsedID = idValue.flatMap(UUID.init(uuidString:))

        switch host {
        case "open-today": return .openToday
        case "open-insights": return .openInsights
        case "new-task": return .newTask
        case "toggle-active": return .toggleActive
        case "toggle-task":
            guard let parsedID else { return nil }
            return .toggleTask(parsedID)
        case "complete-task":
            guard let parsedID else { return nil }
            return .completeTask(parsedID)
        case "open-task":
            guard let parsedID else { return nil }
            return .openTask(parsedID)
        default:
            return nil
        }
    }
}

struct WidgetProjectItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let colorHex: String
}

struct WidgetTaskItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let projectID: UUID?
    let projectName: String
    let projectColorHex: String
    let isCompleted: Bool
    let isRunning: Bool
    let estimatedMinutes: Int
    let dueLabel: String?
    let priorityRawValue: Int
}

struct WidgetDayBar: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let seconds: TimeInterval
    let progress: Double
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    let updatedAt: Date
    let activeTaskID: UUID?
    let activeTaskTitle: String?
    let activeProjectName: String?
    let activeProjectColorHex: String?
    let activeSessionStartTime: Date?
    let activeAccumulatedSeconds: TimeInterval
    let focusModeRaw: String
    let pomodoroDurationSeconds: TimeInterval
    let isOnBreak: Bool
    let todayTrackedSeconds: TimeInterval
    let dailyGoalSeconds: TimeInterval
    let deepWorkRatio: Double
    let completedTodayCount: Int
    let totalTodayCount: Int
    let currentStreakDays: Int
    let weeklyBars: [WidgetDayBar]
    let projects: [WidgetProjectItem]
    let todayTasks: [WidgetTaskItem]

    var goalProgress: Double {
        guard dailyGoalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, todayTrackedSeconds / dailyGoalSeconds))
    }

    var isTimerRunning: Bool {
        activeTaskID != nil && activeSessionStartTime != nil
    }

    static var empty: WidgetSnapshot {
        WidgetSnapshot(
            updatedAt: .now,
            activeTaskID: nil,
            activeTaskTitle: nil,
            activeProjectName: nil,
            activeProjectColorHex: nil,
            activeSessionStartTime: nil,
            activeAccumulatedSeconds: 0,
            focusModeRaw: "stopwatch",
            pomodoroDurationSeconds: 25 * 60,
            isOnBreak: false,
            todayTrackedSeconds: 0,
            dailyGoalSeconds: 4 * 3600,
            deepWorkRatio: 0,
            completedTodayCount: 0,
            totalTodayCount: 0,
            currentStreakDays: 0,
            weeklyBars: ["M", "T", "W", "T", "F", "S", "S"].enumerated().map { idx, label in
                WidgetDayBar(id: "\(idx)", label: label, seconds: 0, progress: 0)
            },
            projects: [],
            todayTasks: []
        )
    }

    static var preview: WidgetSnapshot {
        let designID = UUID()
        let appID = UUID()
        return WidgetSnapshot(
            updatedAt: .now,
            activeTaskID: UUID(),
            activeTaskTitle: "Finalize Insights layout",
            activeProjectName: "ZeroIn",
            activeProjectColorHex: "#3B82F6",
            activeSessionStartTime: Date().addingTimeInterval(-18 * 60),
            activeAccumulatedSeconds: 42 * 60,
            focusModeRaw: "pomodoro",
            pomodoroDurationSeconds: 25 * 60,
            isOnBreak: false,
            todayTrackedSeconds: 2.5 * 3600,
            dailyGoalSeconds: 4 * 3600,
            deepWorkRatio: 0.72,
            completedTodayCount: 4,
            totalTodayCount: 7,
            currentStreakDays: 6,
            weeklyBars: [
                WidgetDayBar(id: "0", label: "M", seconds: 3.1 * 3600, progress: 0.78),
                WidgetDayBar(id: "1", label: "T", seconds: 4.2 * 3600, progress: 1.0),
                WidgetDayBar(id: "2", label: "W", seconds: 2.8 * 3600, progress: 0.70),
                WidgetDayBar(id: "3", label: "T", seconds: 3.6 * 3600, progress: 0.90),
                WidgetDayBar(id: "4", label: "F", seconds: 2.5 * 3600, progress: 0.62),
                WidgetDayBar(id: "5", label: "S", seconds: 1.2 * 3600, progress: 0.30),
                WidgetDayBar(id: "6", label: "S", seconds: 0.8 * 3600, progress: 0.20)
            ],
            projects: [
                WidgetProjectItem(id: appID, name: "ZeroIn", colorHex: "#3B82F6"),
                WidgetProjectItem(id: designID, name: "Design", colorHex: "#A855F7")
            ],
            todayTasks: [
                WidgetTaskItem(id: UUID(), title: "Finalize Insights layout", projectID: appID, projectName: "ZeroIn", projectColorHex: "#3B82F6", isCompleted: false, isRunning: true, estimatedMinutes: 45, dueLabel: "Today", priorityRawValue: 3),
                WidgetTaskItem(id: UUID(), title: "Polish widget themes", projectID: designID, projectName: "Design", projectColorHex: "#A855F7", isCompleted: false, isRunning: false, estimatedMinutes: 30, dueLabel: "Today", priorityRawValue: 2),
                WidgetTaskItem(id: UUID(), title: "Write unit tests", projectID: appID, projectName: "ZeroIn", projectColorHex: "#3B82F6", isCompleted: false, isRunning: false, estimatedMinutes: 25, dueLabel: nil, priorityRawValue: 1),
                WidgetTaskItem(id: UUID(), title: "Ship v1.2 notes", projectID: appID, projectName: "ZeroIn", projectColorHex: "#3B82F6", isCompleted: true, isRunning: false, estimatedMinutes: 15, dueLabel: "Today", priorityRawValue: 0)
            ]
        )
    }

    static func formatCompactDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 && minutes > 0 {
            return "\(hours)h \(minutes)m"
        } else if hours > 0 {
            return "\(hours)h"
        }
        return "\(minutes)m"
    }
}

enum WidgetSnapshotStore {
    static func load(from url: URL = ZeroInWidgetConstants.snapshotURL()) -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: url) else {
            return .empty
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WidgetSnapshot.self, from: data)) ?? .empty
    }

    static func save(_ snapshot: WidgetSnapshot, to url: URL = ZeroInWidgetConstants.snapshotURL()) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            // Silently ignore snapshot write failures to avoid disrupting the UI.
        }
    }
}
