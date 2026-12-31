import XCTest
@testable import ZeroIn

final class WidgetSnapshotTests: XCTestCase {
    func testSnapshotRoundTripAndCommandParsing() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zeroin-widget-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let original = WidgetSnapshot.preview
        WidgetSnapshotStore.save(original, to: tempURL)
        let loaded = WidgetSnapshotStore.load(from: tempURL)

        XCTAssertEqual(loaded.activeTaskTitle, original.activeTaskTitle)
        XCTAssertEqual(loaded.todayTasks.count, original.todayTasks.count)
        XCTAssertEqual(loaded.weeklyBars.count, 7)
        XCTAssertEqual(loaded.goalProgress, original.goalProgress, accuracy: 0.001)

        let id = UUID()
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.openToday)), .openToday)
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.openInsights)), .openInsights)
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.toggleActive)), .toggleActive)
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.newTask)), .newTask)
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.toggleTask(id))), .toggleTask(id))
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.completeTask(id))), .completeTask(id))
        XCTAssertEqual(WidgetCommand.parse(url: ZeroInWidgetConstants.commandURL(.openTask(id))), .openTask(id))
    }
}
