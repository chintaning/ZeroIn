import AppKit
import Foundation
import Observation
import SwiftUI

struct BoardStatus: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var symbolName: String
    /// Non-nil for the 3 built-in statuses (`.todo`, `.inProgress`, `.done`), nil for user-added statuses.
    var builtInRawValue: Int?
    var sortOrder: Int

    var builtInStatus: TaskStatus? {
        guard let builtInRawValue else { return nil }
        return TaskStatus(rawValue: builtInRawValue)
    }

    var isDone: Bool {
        builtInStatus == .done
    }

    var isBuiltIn: Bool {
        builtInStatus != nil
    }

    static let todoDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let inProgressDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let doneDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    static let defaultStatuses: [BoardStatus] = [
        BoardStatus(id: todoDefaultID, title: "To Do", symbolName: "circle", builtInRawValue: TaskStatus.todo.rawValue, sortOrder: 0),
        BoardStatus(id: inProgressDefaultID, title: "In Progress", symbolName: "bolt.circle.fill", builtInRawValue: TaskStatus.inProgress.rawValue, sortOrder: 1),
        BoardStatus(id: doneDefaultID, title: "Done", symbolName: "checkmark.circle.fill", builtInRawValue: TaskStatus.done.rawValue, sortOrder: 2),
    ]

    private static let customSymbolsKey = "zeroin.status.customSymbols"

    static let symbolOptions: [String] = [
        "circle",
        "bolt.circle.fill",
        "clock.circle.fill",
        "eye.circle.fill",
        "pause.circle.fill",
        "flag.circle.fill",
        "sparkles",
        "tray.circle.fill",
        "flame.circle.fill",
        "checkmark.circle.fill",
        "play.circle.fill",
        "hourglass.circle.fill",
        "exclamationmark.circle.fill",
        "questionmark.circle.fill",
        "paperplane.circle.fill",
        "bookmark.circle.fill",
        "star.circle.fill",
        "tag.circle.fill",
        "archivebox.circle.fill",
        "arrow.triangle.2.circlepath.circle.fill"
    ]

    static var customSymbols: [String] {
        UserDefaults.standard.stringArray(forKey: customSymbolsKey) ?? []
    }

    static var allSymbolOptions: [String] {
        var combined = symbolOptions
        for symbol in customSymbols where !combined.contains(symbol) {
            combined.append(symbol)
        }
        return combined
    }

    @discardableResult
    static func addCustomSymbol(_ rawSymbol: String) -> String? {
        let symbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !symbol.isEmpty,
              NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil else {
            return nil
        }
        var current = customSymbols
        if !symbolOptions.contains(symbol) && !current.contains(symbol) {
            current.append(symbol)
            UserDefaults.standard.set(current, forKey: customSymbolsKey)
        }
        return symbol
    }
}

@Observable
@MainActor
final class BoardStatusStore {
    static let shared = BoardStatusStore()

    private enum Key {
        static let statuses = "zeroin.kanban.boardStatuses.v1"
    }

    private let userDefaults: UserDefaults

    var statuses: [BoardStatus] {
        didSet {
            persist()
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let data = userDefaults.data(forKey: Key.statuses),
           let decoded = try? JSONDecoder().decode([BoardStatus].self, from: data),
           !decoded.isEmpty {
            self.statuses = Self.normalized(decoded)
        } else {
            self.statuses = BoardStatus.defaultStatuses
        }
    }

    var orderedStatuses: [BoardStatus] {
        statuses.sorted { $0.sortOrder < $1.sortOrder }
    }

    var todoFallbackStatus: BoardStatus {
        orderedStatuses.first(where: { $0.builtInStatus == .todo })
            ?? orderedStatuses.first(where: { !$0.isDone })
            ?? BoardStatus.defaultStatuses[0]
    }

    var doneStatus: BoardStatus {
        orderedStatuses.first(where: { $0.isDone }) ?? BoardStatus.defaultStatuses[2]
    }

    func resolve(for task: TaskItem) -> BoardStatus {
        if task.isCompleted {
            return doneStatus
        }
        if let customID = task.customStatusID,
           let matched = statuses.first(where: { $0.id == customID && !$0.isDone }) {
            return matched
        }
        let builtIn = task.status
        return statuses.first(where: { $0.builtInStatus == builtIn }) ?? todoFallbackStatus
    }

    func matches(_ task: TaskItem, status: BoardStatus) -> Bool {
        resolve(for: task).id == status.id
    }

    @discardableResult
    func addStatus(title: String, symbolName: String = "clock.circle.fill") -> BoardStatus? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Insert custom statuses right before Done so Done stays at the right end by default.
        let ordered = orderedStatuses
        let doneIndex = ordered.firstIndex(where: \.isDone) ?? ordered.count
        let newStatus = BoardStatus(
            id: UUID(),
            title: trimmed,
            symbolName: symbolName,
            builtInRawValue: nil,
            sortOrder: doneIndex
        )

        var updated = ordered
        updated.insert(newStatus, at: doneIndex)
        statuses = Self.reindexed(updated)
        return statuses.first(where: { $0.id == newStatus.id })
    }

    func updateStatus(id: UUID, title: String? = nil, symbolName: String? = nil) {
        guard let index = statuses.firstIndex(where: { $0.id == id }) else { return }
        var updated = statuses
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                updated[index].title = trimmed
            }
        }
        if let symbolName {
            updated[index].symbolName = symbolName
        }
        statuses = updated
    }

    func moveStatus(id: UUID, direction: Int) {
        var ordered = orderedStatuses
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { return }
        let target = index + direction
        guard target >= 0, target < ordered.count else { return }
        ordered.swapAt(index, target)
        statuses = Self.reindexed(ordered)
    }

    func deleteStatus(id: UUID, migratingTasksIn tasks: [TaskItem] = []) {
        guard let target = statuses.first(where: { $0.id == id }), !target.isBuiltIn else { return }
        let fallback = todoFallbackStatus
        for task in tasks where task.customStatusID == id {
            task.customStatusID = nil
            task.status = fallback.builtInStatus ?? .todo
        }
        statuses = Self.reindexed(orderedStatuses.filter { $0.id != id })
    }

    func resetToDefaults(migratingTasksIn tasks: [TaskItem] = []) {
        for task in tasks where task.customStatusID != nil {
            task.customStatusID = nil
            if !task.isCompleted {
                task.status = .todo
            }
        }
        statuses = BoardStatus.defaultStatuses
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(statuses) {
            userDefaults.set(data, forKey: Key.statuses)
        }
    }

    private static func normalized(_ list: [BoardStatus]) -> [BoardStatus] {
        var result = list
        for fallback in BoardStatus.defaultStatuses {
            if !result.contains(where: { $0.builtInRawValue == fallback.builtInRawValue }) {
                result.append(fallback)
            }
        }
        return reindexed(result.sorted { $0.sortOrder < $1.sortOrder })
    }

    private static func reindexed(_ list: [BoardStatus]) -> [BoardStatus] {
        list.enumerated().map { idx, item in
            var copy = item
            copy.sortOrder = idx
            return copy
        }
    }
}
