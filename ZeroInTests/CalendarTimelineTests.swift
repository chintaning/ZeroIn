import XCTest
@testable import ZeroIn

@MainActor
final class CalendarTimelineTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 2 // Monday
        return cal
    }

    func testClippedBlocksSplitsMidnightCrossingSessionAcrossDays() {
        let cal = calendar
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 0))!
        let day2 = cal.date(byAdding: .day, value: 1, to: day1)!

        let task = TaskItem(title: "Late Focus")
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 23, minute: 30))!
        let end = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 0, minute: 45))!
        let session = TimeSession(startTime: start, endTime: end, task: task)

        let day1Blocks = TimelineLayoutHelper.clippedBlocks(from: [session], on: day1, now: end, calendar: cal)
        XCTAssertEqual(day1Blocks.count, 1)
        XCTAssertEqual(day1Blocks[0].startMinuteOfDay, 23 * 60 + 30, accuracy: 0.01)
        XCTAssertEqual(day1Blocks[0].durationMinutes, 30, accuracy: 0.01)

        let day2Blocks = TimelineLayoutHelper.clippedBlocks(from: [session], on: day2, now: end, calendar: cal)
        XCTAssertEqual(day2Blocks.count, 1)
        XCTAssertEqual(day2Blocks[0].startMinuteOfDay, 0, accuracy: 0.01)
        XCTAssertEqual(day2Blocks[0].durationMinutes, 45, accuracy: 0.01)
    }

    func testClippedBlocksIncludesLiveRunningSessionUpToNow() {
        let cal = calendar
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 0))!
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 14, minute: 0))!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 14, minute: 22))!

        let task = TaskItem(title: "Active Sprint")
        let runningSession = TimeSession(startTime: start, endTime: nil, task: task)

        let blocks = TimelineLayoutHelper.clippedBlocks(from: [runningSession], on: day, now: now, calendar: cal)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertTrue(blocks[0].isRunning)
        XCTAssertEqual(blocks[0].durationMinutes, 22, accuracy: 0.01)
    }

    func testSnappedMinuteOfDayRoundsTo15MinuteIncrements() {
        let hourHeight: CGFloat = 60
        XCTAssertEqual(TimelineLayoutHelper.snappedMinuteOfDay(forY: 0, hourHeight: hourHeight), 0)
        XCTAssertEqual(TimelineLayoutHelper.snappedMinuteOfDay(forY: 14, hourHeight: hourHeight), 15)
        XCTAssertEqual(TimelineLayoutHelper.snappedMinuteOfDay(forY: 88, hourHeight: hourHeight), 90)
        XCTAssertEqual(TimelineLayoutHelper.snappedMinuteOfDay(forY: 1500, hourHeight: hourHeight), 24 * 60)
    }
}
