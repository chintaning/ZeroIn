import XCTest
@testable import ZeroIn

@MainActor
final class HistoryAndFormattingTests: XCTestCase {
    func testClockFormattingUnderAndOverOneHour() {
        XCTAssertEqual(TimeFormatting.formatClock(0), "00:00")
        XCTAssertEqual(TimeFormatting.formatClock(75), "01:15")
        XCTAssertEqual(TimeFormatting.formatClock(2535), "42:15")
        XCTAssertEqual(TimeFormatting.formatClock(3665), "1:01:05")
    }

    func testCompactFormatting() {
        XCTAssertEqual(TimeFormatting.formatCompact(0), "0m")
        XCTAssertEqual(TimeFormatting.formatCompact(45), "45s")
        XCTAssertEqual(TimeFormatting.formatCompact(1800), "30m")
        XCTAssertEqual(TimeFormatting.formatCompact(3600), "1h")
        XCTAssertEqual(TimeFormatting.formatCompact(5100), "1h 25m")
    }

    func testMenuBarLabelFormattingAndTruncation() {
        XCTAssertEqual(
            TimeFormatting.formatMenuBarLabel(title: "HexIt UI", elapsed: 2535),
            "▶ HexIt UI · 42:15"
        )

        let longTitle = "Very Long Task Title That Exceeds Limit"
        let formatted = TimeFormatting.formatMenuBarLabel(title: longTitle, elapsed: 65, maxTitleLength: 12)
        XCTAssertTrue(formatted.hasPrefix("▶ "))
        XCTAssertTrue(formatted.contains("… · 01:05"))
    }

    func testMilestoneScheduleIntervals() {
        XCTAssertTrue(MilestoneScheduleMode.off.milestoneIntervals(customMinutes: 30).isEmpty)
        XCTAssertEqual(MilestoneScheduleMode.thirtyAndOneHour.milestoneIntervals(customMinutes: 30), [1800, 3600])
        XCTAssertEqual(MilestoneScheduleMode.every30Minutes.milestoneIntervals(customMinutes: 30).prefix(3), [1800, 3600, 5400])
        XCTAssertEqual(MilestoneScheduleMode.every1Hour.milestoneIntervals(customMinutes: 30).prefix(2), [3600, 7200])
        XCTAssertEqual(MilestoneScheduleMode.customMinutes.milestoneIntervals(customMinutes: 15).prefix(2), [900, 1800])
    }

    func testProjectProgressAndSessionUpdate() {
        let project = Project(name: "ZeroIn")
        let t1 = TaskItem(title: "Task 1", isCompleted: true, project: project)
        let t2 = TaskItem(title: "Task 2", isCompleted: false, project: project)
        project.tasks = [t1, t2]

        let start = Date(timeIntervalSince1970: 1_000)
        let session = TimeSession(startTime: start, endTime: start.addingTimeInterval(600), task: t1)
        t1.sessions = [session]

        XCTAssertEqual(project.completionProgress, 0.5, accuracy: 0.001)
        XCTAssertEqual(project.totalTrackedTime(), 600, accuracy: 0.001)

        session.updateInterval(start: start, end: start.addingTimeInterval(1500))
        XCTAssertEqual(session.duration, 1500, accuracy: 0.001)
        XCTAssertEqual(project.totalTrackedTime(), 1500, accuracy: 0.001)
    }

    func testHistoryExporterCSVAndMarkdown() {
        let project = Project(name: "ZeroIn")
        let task = TaskItem(title: "Ship, v2", status: .inProgress, project: project)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let session = TimeSession(startTime: start, endTime: start.addingTimeInterval(1800), task: task)

        let csv = HistoryExporter.exportCSV(sessions: [session], referenceDate: start)
        XCTAssertTrue(csv.contains("Date,Start,End,DurationSeconds,DurationFormatted,Project,Task,Status"))
        XCTAssertTrue(csv.contains("1800,30:00,ZeroIn,\"Ship, v2\",In Progress"))

        let md = HistoryExporter.exportMarkdown(
            sessions: [session],
            projectSummaries: [(id: project.id.uuidString, name: "ZeroIn", colorHex: project.colorHex, duration: 1800)],
            rangeTitle: "This Week",
            referenceDate: start
        )
        XCTAssertTrue(md.contains("# ZeroIn Time Report — This Week"))
        XCTAssertTrue(md.contains("**ZeroIn:** 30m"))
        XCTAssertTrue(md.contains("| ZeroIn | Ship, v2 | 30:00 |"))
    }

    func testFutureScheduledBlockCountsZeroTrackedTime() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let task = TaskItem(title: "Future Block")

        let past = TimeSession(
            startTime: now.addingTimeInterval(-3600),
            endTime: now.addingTimeInterval(-1800),
            task: task
        )
        let future = TimeSession(
            startTime: now.addingTimeInterval(1800),
            endTime: now.addingTimeInterval(5400),
            task: task
        )
        task.sessions = [past, future]

        XCTAssertEqual(future.elapsedDuration(at: now), 0)
        XCTAssertEqual(task.totalDuration(at: now), 1800)
    }
}
