import XCTest
@testable import ZeroIn

final class QuickAddParserTests: XCTestCase {
    func testPlainTitleWithoutProjectTag() {
        let result = QuickAddParser.parse("Write release notes")
        XCTAssertEqual(result.title, "Write release notes")
        XCTAssertNil(result.projectName)
    }

    func testTrailingProjectTag() {
        let result = QuickAddParser.parse("Design menu bar icon #ZeroIn")
        XCTAssertEqual(result.title, "Design menu bar icon")
        XCTAssertEqual(result.projectName, "ZeroIn")
    }

    func testQuotedMultiWordProjectTag() {
        let result = QuickAddParser.parse("Review contract #\"Client Work\" today")
        XCTAssertEqual(result.title, "Review contract today")
        XCTAssertEqual(result.projectName, "Client Work")
    }

    func testEmptyOrWhitespaceOnly() {
        let result = QuickAddParser.parse("   ")
        XCTAssertEqual(result.title, "")
        XCTAssertNil(result.projectName)
    }

    func testTagOnlyProducesEmptyTitle() {
        let result = QuickAddParser.parse("#ZeroIn")
        XCTAssertEqual(result.title, "")
        XCTAssertEqual(result.projectName, "ZeroIn")
    }

    func testDueDateDDMMCurrentYearAndRollover() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let reference = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 10))!

        // @3012 -> Dec 30, 2026
        let sameYear = QuickAddParser.parse("Ship build #ZeroIn @3012", referenceDate: reference, calendar: calendar)
        XCTAssertEqual(sameYear.title, "Ship build")
        XCTAssertEqual(sameYear.projectName, "ZeroIn")
        let expectedDec30 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30))
        XCTAssertEqual(sameYear.dueDate, expectedDec30)

        // @0501 -> Jan 5, 2027 (rolls over since Jan 5, 2026 is in the past)
        let nextYear = QuickAddParser.parse("Pay invoice @0501", referenceDate: reference, calendar: calendar)
        XCTAssertEqual(nextYear.title, "Pay invoice")
        let expectedJan5 = calendar.date(from: DateComponents(year: 2027, month: 1, day: 5))
        XCTAssertEqual(nextYear.dueDate, expectedJan5)

        // Invalid date @9999 is ignored and kept in title
        let invalid = QuickAddParser.parse("Check code @9999", referenceDate: reference, calendar: calendar)
        XCTAssertEqual(invalid.title, "Check code @9999")
        XCTAssertNil(invalid.dueDate)
    }

    func testDueDateTodayAndTomorrowKeywords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let reference = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 14))!

        let todayResult = QuickAddParser.parse("Fix bug @today", referenceDate: reference, calendar: calendar)
        XCTAssertEqual(todayResult.title, "Fix bug")
        XCTAssertEqual(todayResult.dueDate, calendar.startOfDay(for: reference))

        let tomorrowResult = QuickAddParser.parse("Review PR @tomorrow", referenceDate: reference, calendar: calendar)
        XCTAssertEqual(tomorrowResult.title, "Review PR")
        XCTAssertEqual(tomorrowResult.dueDate, calendar.date(from: DateComponents(year: 2026, month: 12, day: 20)))
    }
}
