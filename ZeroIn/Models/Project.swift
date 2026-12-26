import AppKit
import Foundation
import SwiftData

enum ProjectIconPalette {
    static let defaultIcon = "folder.fill"
    private static let customIconsKey = "zeroin.project.customIcons"

    static let icons: [String] = [
        "folder.fill",
        "bolt.fill",
        "hammer.fill",
        "sparkles",
        "terminal.fill",
        "laptopcomputer",
        "book.fill",
        "paintbrush.fill",
        "chart.bar.fill",
        "flag.fill",
        "star.fill",
        "tray.full.fill",
        "film.fill",
        "video.fill",
        "camera.fill",
        "music.note",
        "globe",
        "doc.text.fill",
        "chevron.left.forwardslash.chevron.right",
        "cube.fill",
        "briefcase.fill",
        "lightbulb.fill",
        "target",
        "paperplane.fill"
    ]

    static var customIcons: [String] {
        UserDefaults.standard.stringArray(forKey: customIconsKey) ?? []
    }

    static var allIcons: [String] {
        var combined = icons
        for icon in customIcons where !combined.contains(icon) {
            combined.append(icon)
        }
        return combined
    }

    @discardableResult
    static func addCustomIcon(_ rawSymbol: String) -> String? {
        let symbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !symbol.isEmpty,
              NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil else {
            return nil
        }
        var current = customIcons
        if !icons.contains(symbol) && !current.contains(symbol) {
            current.append(symbol)
            UserDefaults.standard.set(current, forKey: customIconsKey)
        }
        return symbol
    }
}

@Model
final class Project {
    var id: UUID
    var name: String
    var colorHex: String
    var iconName: String = ProjectIconPalette.defaultIcon
    var notes: String = ""
    var isPinned: Bool = false
    var defaultPriorityRawValue: Int = 0
    var autoMatchKeyword: String = ""
    var isArchived: Bool
    var createdAt: Date
    var sortOrder: Int

    @Relationship(deleteRule: .nullify, inverse: \TaskItem.project)
    var tasks: [TaskItem] = []

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = ProjectPalette.defaultHex,
        iconName: String = ProjectIconPalette.defaultIcon,
        notes: String = "",
        isPinned: Bool = false,
        defaultPriority: TaskPriority = .none,
        isArchived: Bool = false,
        createdAt: Date = .now,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.iconName = iconName
        self.notes = notes
        self.isPinned = isPinned
        self.defaultPriorityRawValue = defaultPriority.rawValue
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.sortOrder = sortOrder
    }

    var autoMatchKeywords: [String] {
        autoMatchKeyword
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func matchesContext(appName: String, windowTitle: String?) -> Bool {
        let context = [appName, windowTitle].compactMap { $0 }.joined(separator: " ")
        guard !context.isEmpty else { return false }
        return autoMatchKeywords.contains { context.localizedCaseInsensitiveContains($0) }
    }

    var defaultPriority: TaskPriority {
        get { TaskPriority(rawValue: defaultPriorityRawValue) ?? .none }
        set { defaultPriorityRawValue = newValue.rawValue }
    }

    var activeTasks: [TaskItem] {
        tasks
            .filter { !$0.isCompleted }
            .sorted {
                if $0.sortOrder != $1.sortOrder {
                    return $0.sortOrder < $1.sortOrder
                }
                return $0.createdAt < $1.createdAt
            }
    }

    var completedTasks: [TaskItem] {
        tasks
            .filter { $0.isCompleted }
            .sorted {
                ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt)
            }
    }

    var completionProgress: Double {
        guard !tasks.isEmpty else { return 0 }
        return Double(completedTasks.count) / Double(tasks.count)
    }

    func totalTrackedTime(at referenceDate: Date = .now) -> TimeInterval {
        tasks.reduce(0) { $0 + $1.totalDuration(at: referenceDate) }
    }
}
