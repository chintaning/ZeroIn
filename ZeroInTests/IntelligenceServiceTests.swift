import XCTest
@testable import ZeroIn

@MainActor
final class IntelligenceServiceTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var service: IntelligenceService!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "zeroin.ai.tests.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)!
        service = IntelligenceService(userDefaults: userDefaults)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testHeuristicParseTaskExtractsProjectPriorityDateAndDuration() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 0))!

        let parsed = service.heuristicParseTask(
            "Finish client reel edit tomorrow high priority 2h",
            existingProjects: ["Client", "ZeroIn"],
            referenceDate: ref,
            calendar: cal
        )

        XCTAssertEqual(parsed.title, "Finish client reel edit")
        XCTAssertEqual(parsed.projectName, "Client")
        XCTAssertEqual(parsed.priority, .high)
        XCTAssertEqual(parsed.estimatedMinutes, 120)
        XCTAssertEqual(parsed.dueDate, cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0, minute: 0))!)
        XCTAssertTrue(parsed.autoMatchKeywords.contains("After Effects"))
    }

    func testGenerateSubtasksHeuristicCoversCommonCategories() {
        let bugSteps = service.generateSubtasksHeuristic(for: "Fix login crash bug")
        XCTAssertEqual(bugSteps.count, 3)
        XCTAssertTrue(bugSteps[0].localizedCaseInsensitiveContains("reproduce"))

        let releaseSteps = service.generateSubtasksHeuristic(for: "Ship v1.1 release")
        XCTAssertEqual(releaseSteps.count, 3)
    }

    func testRankFocusQueuePrioritizesHighPriorityAndToday() {
        let low = TaskItem(title: "Low", priority: .low, isToday: false, sortOrder: 0)
        let highToday = TaskItem(title: "High Today", priority: .high, isToday: true, sortOrder: 1)
        let ranked = service.rankFocusQueue([low, highToday])
        XCTAssertEqual(ranked.map(\.title), ["High Today", "Low"])
    }

    func testSuggestTaskForUnmatchedAppMatchesSemanticTokens() {
        let xcodeTask = TaskItem(title: "Fix ZeroIn swift build")
        let figmaTask = TaskItem(title: "Design landing page")
        let match = service.suggestTaskForUnmatchedApp(
            appName: "Xcode",
            windowTitle: "ZeroIn.xcodeproj — Fix build",
            tasks: [figmaTask, xcodeTask]
        )
        XCTAssertEqual(match?.id, xcodeTask.id)
    }

    func testHeuristicAnswerSupportsYesterdayQueries() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 15, minute: 0))!
        let yesterdayStart = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10, minute: 0))!
        let yesterdayEnd = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 11, minute: 30))!

        let task = TaskItem(title: "Edit promo video")
        let ySession = TimeSession(startTime: yesterdayStart, endTime: yesterdayEnd, task: task)
        task.sessions = [ySession]

        let answer = service.heuristicAnswer(
            query: "what did I work on yesterday?",
            tasks: [task],
            sessions: [ySession],
            now: now
        )
        XCTAssertTrue(answer.contains("Yesterday"))
        XCTAssertTrue(answer.contains("1h 30m"))
        XCTAssertTrue(answer.contains("Edit promo video"))
    }
}
