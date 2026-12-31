import XCTest
@testable import ZeroIn

final class FocusInsightsCalculatorTests: XCTestCase {
    func testComputesTodayProgressDeepWorkAndStreak() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 15))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: now)!

        let sessions = [
            // Today: 30m deep work + 15m shallow = 45m total, 66.7% deep
            FocusInsightsCalculator.SessionInput(
                id: UUID(), taskID: UUID(), taskTitle: "Deep Spec", projectID: nil,
                projectName: "ZeroIn", projectColorHex: "#3B82F6",
                startTime: calendar.date(byAdding: .hour, value: -3, to: now)!,
                endTime: calendar.date(byAdding: .minute, value: -150, to: now)!,
                durationSeconds: 30 * 60, isRunning: false
            ),
            FocusInsightsCalculator.SessionInput(
                id: UUID(), taskID: UUID(), taskTitle: "Quick Fix", projectID: nil,
                projectName: "ZeroIn", projectColorHex: "#3B82F6",
                startTime: calendar.date(byAdding: .hour, value: -1, to: now)!,
                endTime: calendar.date(byAdding: .minute, value: -45, to: now)!,
                durationSeconds: 15 * 60, isRunning: false
            ),
            // Yesterday & 2 days ago for a 3-day streak
            FocusInsightsCalculator.SessionInput(
                id: UUID(), taskID: UUID(), taskTitle: "Yesterday Work", projectID: nil,
                projectName: "Design", projectColorHex: "#A855F7",
                startTime: yesterday, endTime: yesterday.addingTimeInterval(3600),
                durationSeconds: 3600, isRunning: false
            ),
            FocusInsightsCalculator.SessionInput(
                id: UUID(), taskID: UUID(), taskTitle: "Older Work", projectID: nil,
                projectName: "Design", projectColorHex: "#A855F7",
                startTime: twoDaysAgo, endTime: twoDaysAgo.addingTimeInterval(1800),
                durationSeconds: 1800, isRunning: false
            )
        ]

        let tasks = [
            FocusInsightsCalculator.TaskInput(
                id: UUID(), title: "Shipped task", projectColorHex: "#3B82F6",
                estimatedMinutes: 30, actualSeconds: 30 * 60,
                isCompleted: true, completedAt: now,
                isIncludedInToday: true, isArchived: false
            ),
            FocusInsightsCalculator.TaskInput(
                id: UUID(), title: "Remaining task", projectColorHex: "#3B82F6",
                estimatedMinutes: 30, actualSeconds: 60 * 60,
                isCompleted: false, completedAt: nil,
                isIncludedInToday: true, isArchived: false
            )
        ]

        let report = FocusInsightsCalculator.compute(
            sessions: sessions,
            tasks: tasks,
            dailyGoalMinutes: 90,
            referenceDate: now,
            calendar: calendar
        )

        XCTAssertEqual(report.today.trackedSeconds, 45 * 60, accuracy: 0.1)
        XCTAssertEqual(report.today.goalProgress, 0.5, accuracy: 0.001)
        XCTAssertEqual(report.today.deepWorkRatio, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(report.today.completedTodayCount, 1)
        XCTAssertEqual(report.today.remainingTodayCount, 1)
        XCTAssertEqual(report.today.currentStreakDays, 3)
        XCTAssertEqual(report.weeklyTrend.count, 8)
        XCTAssertEqual(report.heatmap.count, 7 * 24)
        XCTAssertEqual(report.estimateAccuracy.evaluatedCount, 2)
        XCTAssertEqual(report.estimateAccuracy.onTrackCount, 1)
        XCTAssertEqual(report.estimateAccuracy.underestimatedCount, 1)
        XCTAssertNotNil(report.peakHourLabel)
        XCTAssertNotNil(report.peakWeekdayLabel)
    }
}
