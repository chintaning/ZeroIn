import Foundation
import Observation
import SwiftData
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ParsedAITask: Equatable, Sendable {
    var title: String
    var projectName: String?
    var dueDate: Date?
    var priority: TaskPriority
    var estimatedMinutes: Int
    var autoMatchKeywords: [String]
    var subtasks: [String]
}

struct AIActivityGroup: Identifiable, Equatable, Sendable {
    let id = UUID()
    let label: String
    let apps: [String]
    let totalDuration: TimeInterval
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
private struct GenerableParsedTask {
    @Guide(description: "Concise, actionable task title without date/priority/project metadata words")
    var title: String

    @Guide(description: "Matching project name from the provided list if clearly implied, otherwise empty string")
    var projectName: String

    @Guide(description: "Relative due day offset from today: -1 if no due date, 0 for today, 1 for tomorrow, or number of days ahead")
    var dueDaysFromToday: Int

    @Guide(description: "Priority: none, low, medium, or high")
    var priority: String

    @Guide(description: "Estimated focus duration in minutes: 15, 30, 45, 60, 90, or 120")
    var estimatedMinutes: Int

    @Guide(description: "Up to 3 short app or window keywords for auto-tracking, e.g. Xcode, Figma, Safari")
    var autoMatchKeywords: [String]

    @Guide(description: "Up to 4 short subtasks if the input implies multiple steps, otherwise empty")
    var subtasks: [String]
}

@available(macOS 26.0, *)
@Generable
private struct GenerableSubtaskList {
    @Guide(description: "3 to 5 concise, concrete, actionable subtask titles")
    var subtasks: [String]
}

@available(macOS 26.0, *)
@Generable
private struct GenerableKeywordList {
    @Guide(description: "2 to 4 short macOS app names or window title keywords for automatic time tracking")
    var keywords: [String]
}

@available(macOS 26.0, *)
@Generable
private struct GenerableSearchMatch {
    @Guide(description: "Ordered list of matching task titles from most relevant to least relevant")
    var matchingTitles: [String]

    @Guide(description: "Brief 1-2 sentence direct answer to the user's question based on the provided tasks and time")
    var directAnswer: String
}
#endif

@Observable
@MainActor
final class IntelligenceService {
    static let shared = IntelligenceService()

    enum SettingsKey {
        static let aiEnabled = "zeroin.ai.enabled"
    }

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if userDefaults.object(forKey: SettingsKey.aiEnabled) == nil {
            userDefaults.set(true, forKey: SettingsKey.aiEnabled)
        }
    }

    var isEnabled: Bool {
        get { userDefaults.bool(forKey: SettingsKey.aiEnabled) }
        set { userDefaults.set(newValue, forKey: SettingsKey.aiEnabled) }
    }

    var isAppleIntelligenceAvailable: Bool {
        guard isEnabled else { return false }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return false
    }

    var availabilityStatusText: String {
        guard isEnabled else { return "Disabled in ZeroIn Settings" }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return "Apple Intelligence Ready (On-Device)"
            case .unavailable(let reason):
                return "Apple Intelligence Unavailable (\(String(describing: reason))) — using smart heuristics"
            @unknown default:
                return "Apple Intelligence Unavailable — using smart heuristics"
            }
        }
        #endif
        return "Requires macOS 26+ Apple Intelligence — using smart heuristics"
    }

    // MARK: - 1. Natural-Language Task Parsing

    func parseNaturalLanguageTask(
        _ rawInput: String,
        existingProjects: [String],
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) async -> ParsedAITask {
        let base = heuristicParseTask(
            rawInput,
            existingProjects: existingProjects,
            referenceDate: referenceDate,
            calendar: calendar
        )

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let prompt = """
            Parse this task into structured fields.
            Existing projects: \(existingProjects.isEmpty ? "None" : existingProjects.joined(separator: ", "))
            Input: "\(rawInput)"
            """
            do {
                let session = LanguageModelSession(
                    instructions: "You are a crisp productivity parser for a macOS task & time tracker. Extract clean titles, matching project names, relative due days, priority, duration, and keywords."
                )
                let parsed = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt, generating: GenerableParsedTask.self).content
                }
                let cleanTitle = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let matchedProject = parsed.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedProject: String? = matchedProject.isEmpty
                    ? base.projectName
                    : (existingProjects.first { $0.localizedCaseInsensitiveCompare(matchedProject) == .orderedSame } ?? matchedProject)

                let resolvedDue: Date? = {
                    if let explicit = base.dueDate { return explicit }
                    guard parsed.dueDaysFromToday >= 0 else { return nil }
                    return calendar.date(byAdding: .day, value: parsed.dueDaysFromToday, to: calendar.startOfDay(for: referenceDate))
                }()

                let resolvedPriority = TaskPriority.from(string: parsed.priority) ?? base.priority
                let resolvedMinutes = [15, 30, 45, 60, 90, 120].contains(parsed.estimatedMinutes)
                    ? parsed.estimatedMinutes
                    : base.estimatedMinutes

                return ParsedAITask(
                    title: cleanTitle.isEmpty ? base.title : cleanTitle,
                    projectName: resolvedProject,
                    dueDate: resolvedDue,
                    priority: resolvedPriority,
                    estimatedMinutes: resolvedMinutes,
                    autoMatchKeywords: parsed.autoMatchKeywords.filter { !$0.isEmpty },
                    subtasks: parsed.subtasks.filter { !$0.isEmpty }
                )
            } catch {
                return base
            }
        }
        #endif

        return base
    }

    func heuristicParseTask(
        _ rawInput: String,
        existingProjects: [String],
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> ParsedAITask {
        let quick = QuickAddParser.parse(rawInput, referenceDate: referenceDate, calendar: calendar)
        var working = quick.title
        let lower = working.lowercased()

        // Priority extraction
        var priority: TaskPriority = .none
        if lower.contains("urgent") || lower.contains("high priority") || lower.contains("!high") || lower.contains("asap") {
            priority = .high
        } else if lower.contains("medium priority") || lower.contains("!med") {
            priority = .medium
        } else if lower.contains("low priority") || lower.contains("!low") {
            priority = .low
        }

        // Natural due date extraction if QuickAddParser didn't find @tag
        var dueDate = quick.dueDate
        if dueDate == nil {
            let todayStart = calendar.startOfDay(for: referenceDate)
            if lower.contains("today") || lower.contains("tonight") {
                dueDate = todayStart
            } else if lower.contains("tomorrow") {
                dueDate = calendar.date(byAdding: .day, value: 1, to: todayStart)
            } else if lower.contains("next week") {
                dueDate = calendar.date(byAdding: .day, value: 7, to: todayStart)
            }
        }

        // Duration extraction (e.g. "2h", "45m", "30 min")
        let estimatedMinutes = extractEstimatedMinutes(from: lower) ?? estimateMinutesHeuristic(title: working, notes: "")

        // Clean common trailing phrases
        let stripPatterns = [
            #"\b(high|medium|low)\s+priority\b"#,
            #"\b!(high|med|medium|low)\b"#,
            #"\b(?:by\s+)?(today|tomorrow|tonight)\b"#,
            #"\b(\d+)\s*(h|hr|hrs|hour|hours|m|min|mins|minutes)\b"#
        ]
        for pattern in stripPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(working.startIndex..<working.endIndex, in: working)
                working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: "")
            }
        }
        let cleanTitle = working
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let matchedProject = quick.projectName ?? existingProjects.first { project in
            !project.isEmpty && lower.contains(project.lowercased())
        }

        let keywords = suggestAutoMatchKeywordsHeuristic(title: cleanTitle, notes: "", projectName: matchedProject)

        return ParsedAITask(
            title: cleanTitle.isEmpty ? quick.title : cleanTitle,
            projectName: matchedProject,
            dueDate: dueDate,
            priority: priority,
            estimatedMinutes: estimatedMinutes,
            autoMatchKeywords: keywords,
            subtasks: []
        )
    }

    // MARK: - 2. Subtask Breakdown

    func generateSubtasks(for title: String, notes: String = "") async -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let prompt = """
            Break this task into 3 to 5 concrete, short, actionable subtasks.
            Task: "\(title)"
            Notes: "\(notes)"
            """
            do {
                let session = LanguageModelSession(
                    instructions: "Return concise, practical checklist subtasks (max 8 words each)."
                )
                let content = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt, generating: GenerableSubtaskList.self).content
                }
                let items = content.subtasks
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !items.isEmpty { return Array(items.prefix(5)) }
            } catch {}
        }
        #endif

        return generateSubtasksHeuristic(for: title)
    }

    func generateSubtasksHeuristic(for title: String) -> [String] {
        let lower = title.lowercased()
        if lower.contains("bug") || lower.contains("fix") || lower.contains("debug") {
            return ["Reproduce issue and check logs", "Implement and verify fix", "Add regression test"]
        }
        if lower.contains("design") || lower.contains("ui") || lower.contains("figma") {
            return ["Review requirements and references", "Create layout draft", "Polish spacing and export assets"]
        }
        if lower.contains("release") || lower.contains("ship") || lower.contains("launch") {
            return ["Verify tests and build", "Update version & release notes", "Package and publish release"]
        }
        return ["Define scope & key requirements", "Execute core work", "Review and finalize"]
    }

    // MARK: - 3. Auto-Tag Suggestions

    func suggestAutoMatchKeywords(title: String, notes: String = "", projectName: String? = nil) async -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let prompt = """
            Suggest 2 to 4 short macOS app names or window title keywords that indicate the user is working on this task.
            Task: "\(title)"
            Project: "\(projectName ?? "None")"
            Notes: "\(notes)"
            """
            do {
                let session = LanguageModelSession(
                    instructions: "Return short app names (e.g. Xcode, Figma, Safari, Terminal, After Effects) or window keywords."
                )
                let content = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt, generating: GenerableKeywordList.self).content
                }
                let items = content.keywords
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !items.isEmpty { return Array(items.prefix(4)) }
            } catch {}
        }
        #endif

        return suggestAutoMatchKeywordsHeuristic(title: title, notes: notes, projectName: projectName)
    }

    func suggestAutoMatchKeywordsHeuristic(title: String, notes: String, projectName: String?) -> [String] {
        let combined = "\(title) \(notes) \(projectName ?? "")".lowercased()
        var tags: [String] = []
        let mappings: [(String, String)] = [
            ("xcode", "Xcode"), ("swift", "Xcode"), ("build", "Xcode"), ("bug", "Xcode"),
            ("figma", "Figma"), ("design", "Figma"), ("ui", "Figma"),
            ("edit", "After Effects"), ("reel", "After Effects"), ("video", "Premiere"),
            ("doc", "Notes"), ("spec", "Notion"), ("write", "Notion"),
            ("mail", "Mail"), ("email", "Mail"), ("github", "GitHub"), ("pr", "GitHub")
        ]
        for (needle, app) in mappings where combined.contains(needle) {
            if !tags.contains(app) { tags.append(app) }
        }
        if let projectName, !projectName.isEmpty, !tags.contains(projectName) {
            tags.append(projectName)
        }
        return Array(tags.prefix(3))
    }

    // MARK: - 4. Semantic Search & Workspace Q&A

    func semanticSearchAndAnswer(
        query: String,
        tasks: [TaskItem],
        sessions: [TimeSession]
    ) async -> (matchingTasks: [TaskItem], answer: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (tasks, "") }

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let cal = Calendar.current
            let now = Date.now
            let todayStart = cal.startOfDay(for: now)
            let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            let todaySeconds = sessions
                .filter { $0.startTime >= todayStart && $0.startTime <= now }
                .reduce(0.0) { $0 + $1.elapsedDuration(at: now) }
            let yesterdaySessions = sessions.filter { $0.startTime >= yesterdayStart && $0.startTime < todayStart }
            let yesterdaySeconds = yesterdaySessions.reduce(0.0) { $0 + $1.elapsedDuration(at: now) }
            let yesterdayTaskNames = Array(Set(yesterdaySessions.compactMap { $0.task?.title })).prefix(10)
            let yesterdayCompleted = tasks.filter {
                guard $0.isCompleted, let done = $0.completedAt else { return false }
                return done >= yesterdayStart && done < todayStart
            }.prefix(10).map(\.title)
            let taskSummary = tasks.prefix(30).map { t in
                let proj = t.project?.name ?? "None"
                let mins = Int(t.totalDuration() / 60)
                let status = t.isCompleted ? "Done" : t.status.title
                return "- \(t.title) [Project: \(proj), Status: \(status), Priority: \(t.priority.label), Tracked: \(mins)m]"
            }.joined(separator: "\n")

            let prompt = """
            User query: "\(trimmed)"
            Today's tracked time: \(TimeFormatting.formatCompact(todaySeconds))
            Yesterday's tracked time: \(TimeFormatting.formatCompact(yesterdaySeconds))
            Yesterday's tracked tasks: \(yesterdayTaskNames.isEmpty ? "None" : yesterdayTaskNames.joined(separator: ", "))
            Yesterday's completed tasks: \(yesterdayCompleted.isEmpty ? "None" : yesterdayCompleted.joined(separator: ", "))
            Tasks:
            \(taskSummary)
            """
            do {
                let session = LanguageModelSession(
                    instructions: "Match relevant task titles in order of relevance and give a concise 1-2 sentence answer using only the provided task and time data."
                )
                let content = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt, generating: GenerableSearchMatch.self).content
                }
                let titles = content.matchingTitles.map { $0.lowercased() }
                let matched = tasks.filter { task in
                    titles.contains { $0.contains(task.title.lowercased()) || task.title.lowercased().contains($0) }
                }
                let finalTasks = matched.isEmpty ? heuristicSearch(query: trimmed, tasks: tasks) : matched
                return (finalTasks, content.directAnswer)
            } catch {}
        }
        #endif

        let matched = heuristicSearch(query: trimmed, tasks: tasks)
        let answer = heuristicAnswer(query: trimmed, tasks: tasks, sessions: sessions)
        return (matched, answer)
    }

    func heuristicSearch(query: String, tasks: [TaskItem]) -> [TaskItem] {
        let lower = query.lowercased()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: .now)
        let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
        let tokens = lower.split(separator: " ").map(String.init)
        return tasks.filter { task in
            if lower.contains("yesterday") {
                if let completedAt = task.completedAt, completedAt >= yesterdayStart && completedAt < todayStart {
                    return true
                }
                if task.sessions.contains(where: { $0.startTime >= yesterdayStart && $0.startTime < todayStart }) {
                    return true
                }
            }
            if lower.contains("urgent") || lower.contains("high") {
                if task.priority == .high { return true }
            }
            if lower.contains("overdue"), let due = task.dueDate, !task.isCompleted, due < todayStart {
                return true
            }
            if lower.contains("today") && task.isIncludedInToday {
                return true
            }
            let haystack = "\(task.title) \(task.notes) \(task.project?.name ?? "")".lowercased()
            return tokens.contains { haystack.contains($0) }
        }
    }

    func heuristicAnswer(query: String, tasks: [TaskItem], sessions: [TimeSession], now: Date = .now) -> String {
        let lower = query.lowercased()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        if lower.contains("yesterday") {
            let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            let yesterdaySessions = sessions.filter { $0.startTime >= yesterdayStart && $0.startTime < todayStart }
            let yesterdaySeconds = yesterdaySessions.reduce(0.0) { $0 + $1.elapsedDuration(at: now) }
            let workedNames = Array(Set(yesterdaySessions.compactMap { $0.task?.title })).sorted()
            let completedNames = tasks.filter {
                guard $0.isCompleted, let done = $0.completedAt else { return false }
                return done >= yesterdayStart && done < todayStart
            }.map(\.title)
            let combined = Array(Set(workedNames + completedNames)).sorted()
            if combined.isEmpty && yesterdaySeconds <= 0 {
                return "Yesterday you had no logged sessions or completed tasks."
            }
            let summary = combined.prefix(4).joined(separator: ", ")
            let suffix = combined.count > 4 ? " + \(combined.count - 4) more" : ""
            return "Yesterday you tracked \(TimeFormatting.formatCompact(yesterdaySeconds))" + (combined.isEmpty ? "." : " on \(summary)\(suffix).")
        }
        if lower.contains("how much") || lower.contains("hours") || lower.contains("time") {
            let todaySeconds = sessions
                .filter { $0.startTime >= todayStart && $0.startTime <= now }
                .reduce(0.0) { $0 + $1.elapsedDuration(at: now) }
            return "You've tracked \(TimeFormatting.formatCompact(todaySeconds)) today across \(tasks.filter { !$0.isCompleted }.count) active tasks."
        }
        if lower.contains("overdue") {
            let count = tasks.filter { !$0.isCompleted && ($0.dueDate ?? .distantFuture) < todayStart }.count
            return count == 0 ? "You have no overdue tasks." : "You have \(count) overdue task\(count == 1 ? "" : "s")."
        }
        let matches = heuristicSearch(query: query, tasks: tasks)
        return "Found \(matches.count) matching task\(matches.count == 1 ? "" : "s")."
    }

    // MARK: - 5. Duration Estimation & Focus Queue Ranking

    func estimateMinutesHeuristic(title: String, notes: String) -> Int {
        let lower = "\(title) \(notes)".lowercased()
        if lower.contains("quick") || lower.contains("reply") || lower.contains("email") || lower.contains("call") {
            return 15
        }
        if lower.contains("build") || lower.contains("refactor") || lower.contains("edit") || lower.contains("design") {
            return 60
        }
        return 30
    }

    func rankFocusQueue(_ tasks: [TaskItem]) -> [TaskItem] {
        let todayStart = Calendar.current.startOfDay(for: .now)
        return tasks.sorted { lhs, rhs in
            let lScore = focusScore(for: lhs, todayStart: todayStart)
            let rScore = focusScore(for: rhs, todayStart: todayStart)
            if lScore != rScore { return lScore > rScore }
            return lhs.sortOrder < rhs.sortOrder
        }
    }

    private func focusScore(for task: TaskItem, todayStart: Date) -> Int {
        var score = task.priority.rawValue * 30
        if task.isIncludedInToday { score += 25 }
        if let due = task.dueDate {
            if due < todayStart { score += 45 }
            else if Calendar.current.isDate(due, inSameDayAs: todayStart) { score += 30 }
        }
        if task.totalDuration() > 0 { score += 10 } // momentum
        return score
    }

    // MARK: - 6. Smart Break / Pace Nudge

    func paceNudgeMessage(for task: TaskItem, elapsed: TimeInterval) -> String? {
        if elapsed >= 90 * 60 {
            return "You've been on \"\(task.title)\" for over 90m — consider a short break or splitting into a subtask."
        }
        return nil
    }

    // MARK: - 7. Auto-Tracking Suggestions & Session Grouping

    func suggestTaskForUnmatchedApp(
        appName: String,
        windowTitle: String?,
        tasks: [TaskItem]
    ) -> TaskItem? {
        let combined = "\(appName) \(windowTitle ?? "")".lowercased()
        let active = tasks.filter { !$0.isCompleted && !$0.isArchived }
        var bestTask: TaskItem?
        var bestScore = 0

        for task in active {
            var score = 0
            let taskTokens = "\(task.title) \(task.project?.name ?? "") \(task.autoMatchKeyword)"
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
            for token in taskTokens where combined.contains(token) {
                score += 2
            }
            if score > bestScore {
                bestScore = score
                bestTask = task
            }
        }
        return bestScore >= 2 ? bestTask : nil
    }

    func summarizeAppActivityGroups(sessions: [AppUsageSession]) -> [AIActivityGroup] {
        var devTotal: TimeInterval = 0
        var devApps = Set<String>()
        var designTotal: TimeInterval = 0
        var designApps = Set<String>()
        var commsTotal: TimeInterval = 0
        var commsApps = Set<String>()
        var otherTotal: TimeInterval = 0
        var otherApps = Set<String>()

        for s in sessions {
            let d = s.elapsedDuration()
            let lower = s.appName.lowercased()
            if lower.contains("xcode") || lower.contains("terminal") || lower.contains("code") || lower.contains("iterm") {
                devTotal += d; devApps.insert(s.appName)
            } else if lower.contains("figma") || lower.contains("after effects") || lower.contains("photoshop") || lower.contains("sketch") {
                designTotal += d; designApps.insert(s.appName)
            } else if lower.contains("mail") || lower.contains("slack") || lower.contains("messages") || lower.contains("discord") {
                commsTotal += d; commsApps.insert(s.appName)
            } else {
                otherTotal += d; otherApps.insert(s.appName)
            }
        }

        var groups: [AIActivityGroup] = []
        if devTotal > 0 { groups.append(AIActivityGroup(label: "Engineering & Build", apps: Array(devApps).sorted(), totalDuration: devTotal)) }
        if designTotal > 0 { groups.append(AIActivityGroup(label: "Design & Creative", apps: Array(designApps).sorted(), totalDuration: designTotal)) }
        if commsTotal > 0 { groups.append(AIActivityGroup(label: "Communication", apps: Array(commsApps).sorted(), totalDuration: commsTotal)) }
        if otherTotal > 0 { groups.append(AIActivityGroup(label: "Research & General", apps: Array(otherApps).sorted(), totalDuration: otherTotal)) }
        return groups.sorted { $0.totalDuration > $1.totalDuration }
    }

    // MARK: - 8. AI Daily Wrap-Up Coach & Weekly Shipped Report

    func generateDailyCoachSummary(
        completed: [TaskItem],
        remaining: [TaskItem],
        totalFocus: TimeInterval
    ) async -> String {
        let fallback = "Shipped \(completed.count) task\(completed.count == 1 ? "" : "s") with \(TimeFormatting.formatCompact(totalFocus)) of focus. \(remaining.isEmpty ? "Inbox zero for Today!" : "Recommend rolling \(min(3, remaining.count)) priority item\(remaining.count == 1 ? "" : "s") to tomorrow.")"

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let doneTitles = completed.prefix(8).map(\.title).joined(separator: ", ")
            let remTitles = remaining.prefix(6).map(\.title).joined(separator: ", ")
            let prompt = """
            Give a brief, encouraging 2-sentence end-of-day coaching note.
            Focus logged: \(TimeFormatting.formatCompact(totalFocus))
            Completed (\(completed.count)): \(doneTitles.isEmpty ? "None" : doneTitles)
            Remaining (\(remaining.count)): \(remTitles.isEmpty ? "None" : remTitles)
            """
            do {
                let session = LanguageModelSession(instructions: "Be concise, practical, and encouraging.")
                let text = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !text.isEmpty { return text }
            } catch {}
        }
        #endif

        return fallback
    }

    func generateWeeklyShippedReport(summary: WeeklyShippedSummary) async -> String {
        let lines = summary.shippedTasks.prefix(10).map { "• \($0.title)" }.joined(separator: "\n")
        let fallback = """
        Weekly Update (\(TimeFormatting.formatCompact(summary.totalDuration)) focused · \(summary.shippedTasks.count) shipped):
        \(lines.isEmpty ? "• No completed tasks logged this week." : lines)
        """

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAppleIntelligenceAvailable {
            let prompt = """
            Write a crisp, client-ready weekly standup summary (under 100 words) from these shipped tasks and focus time.
            Total Focus: \(TimeFormatting.formatCompact(summary.totalDuration))
            Shipped (\(summary.shippedTasks.count)):
            \(lines)
            """
            do {
                let session = LanguageModelSession(instructions: "Write a clean, professional weekly progress summary with bullet highlights.")
                let text = try await withAITimeout(seconds: 5.0) {
                    try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !text.isEmpty { return text }
            } catch {}
        }
        #endif

        return fallback
    }

    private func extractEstimatedMinutes(from lower: String) -> Int? {
        if let regex = try? NSRegularExpression(pattern: #"\b(\d+)\s*(h|hr|hrs|hour|hours)\b"#),
           let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
           let range = Range(match.range(at: 1), in: lower),
           let hours = Int(lower[range]) {
            return max(15, min(240, hours * 60))
        }
        if let regex = try? NSRegularExpression(pattern: #"\b(\d+)\s*(m|min|mins|minutes)\b"#),
           let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
           let range = Range(match.range(at: 1), in: lower),
           let mins = Int(lower[range]) {
            return max(15, min(240, mins))
        }
        return nil
    }

    private func withAITimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw CancellationError()
            }
            guard let first = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return first
        }
    }
}

private extension TaskPriority {
    static func from(string: String) -> TaskPriority? {
        switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high": return .high
        case "medium", "med": return .medium
        case "low": return .low
        case "none": return TaskPriority.none
        default: return nil
        }
    }
}
