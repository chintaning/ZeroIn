import XCTest
@testable import ZeroIn

@MainActor
final class NotificationServiceTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    func testBuildMorningDigestFiltersIncompleteDueTasksForTargetDay() {
        let cal = calendar
        let targetDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 0))!
        let nextDay = cal.date(byAdding: .day, value: 1, to: targetDay)!

        let dueToday1 = TaskItem(title: "Ship release", dueDate: targetDay)
        let dueToday2 = TaskItem(title: "Write notes", dueDate: cal.date(bySettingHour: 18, minute: 30, second: 0, of: targetDay))
        let completedToday = TaskItem(title: "Already done", isCompleted: true, dueDate: targetDay)
        let dueTomorrow = TaskItem(title: "Future task", dueDate: nextDay)
        let noDueDate = TaskItem(title: "Backlog task")

        let digest = NotificationService.buildMorningDigestContent(
            tasks: [dueToday1, dueToday2, completedToday, dueTomorrow, noDueDate],
            on: targetDay,
            calendar: cal
        )

        XCTAssertNotNil(digest)
        XCTAssertEqual(digest?.title, "ZeroIn · 2 Tasks Due Today")
        XCTAssertEqual(digest?.body, "• Ship release\n• Write notes")
    }

    func testBuildMorningDigestTruncatesAfterFourTasks() {
        let cal = calendar
        let targetDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 0))!
        let tasks = (1...6).map { TaskItem(title: "Task \($0)", dueDate: targetDay) }

        let digest = NotificationService.buildMorningDigestContent(tasks: tasks, on: targetDay, calendar: cal)

        XCTAssertNotNil(digest)
        XCTAssertEqual(digest?.title, "ZeroIn · 6 Tasks Due Today")
        XCTAssertEqual(digest?.body, "• Task 1\n• Task 2\n• Task 3\n• Task 4\n+ 2 more")
    }

    func testBuildMorningDigestReturnsNilWhenNoTasksDue() {
        let cal = calendar
        let targetDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 0))!
        let completed = TaskItem(title: "Done", isCompleted: true, dueDate: targetDay)

        let digest = NotificationService.buildMorningDigestContent(tasks: [completed], on: targetDay, calendar: cal)
        XCTAssertNil(digest)
    }

    func testUpcomingDigestFireDatesSkipsTodayWhenTimeAlreadyPassed() {
        let cal = calendar
        let nowAfter9AM = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 10, minute: 15))!

        let dates = NotificationService.upcomingDigestFireDates(
            hour: 9,
            minute: 0,
            daysAhead: 3,
            now: nowAfter9AM,
            calendar: cal
        )

        XCTAssertEqual(dates.count, 2)
        XCTAssertEqual(cal.component(.day, from: dates[0]), 21)
        XCTAssertEqual(cal.component(.day, from: dates[1]), 22)
    }
}
