import Foundation

struct PeakHourCell: Identifiable, Sendable {
    /// Display index: 0 = Monday ... 6 = Sunday
    let dayIndex: Int
    let hour: Int
    let totalSeconds: TimeInterval
    let intensity: Double

    var id: String { "\(dayIndex)-\(hour)" }
}

struct WeeklyTrendPoint: Identifiable, Sendable {
    let weekStart: Date
    let label: String
    let totalSeconds: TimeInterval
    let deepWorkSeconds: TimeInterval
    let sessionCount: Int
    let tasksCompleted: Int

    var id: Date { weekStart }
}

struct TaskEstimateComparison: Identifiable, Sendable {
    let id: UUID
    let title: String
    let projectColorHex: String
    let estimatedSeconds: TimeInterval
    let actualSeconds: TimeInterval

    var varianceSeconds: TimeInterval {
        actualSeconds - estimatedSeconds
    }

    var accuracyRatio: Double {
        guard estimatedSeconds > 0 else { return 1 }
        return actualSeconds / estimatedSeconds
    }
}

struct EstimateAccuracySummary: Sendable {
    let evaluatedCount: Int
    let averageAccuracyPercent: Double?
    let onTrackCount: Int
    let underestimatedCount: Int
    let overestimatedCount: Int
    let comparisons: [TaskEstimateComparison]
}

struct ProjectFocusSlice: Identifiable, Sendable {
    let id: String
    let name: String
    let colorHex: String
    let totalSeconds: TimeInterval
    let share: Double
}

struct TodaySessionItem: Identifiable, Sendable {
    let id: UUID
    let taskID: UUID?
    let taskTitle: String
    let projectName: String
    let projectColorHex: String
    let startTime: Date
    let endTime: Date?
    let durationSeconds: TimeInterval
    let isDeepWork: Bool
    let isRunning: Bool
}

struct TodayFocusSnapshot: Sendable {
    let trackedSeconds: TimeInterval
    let goalSeconds: TimeInterval
    let goalProgress: Double
    let deepWorkSeconds: TimeInterval
    let deepWorkRatio: Double
    let completedTodayCount: Int
    let remainingTodayCount: Int
    let sessionCount: Int
    let longestSessionSeconds: TimeInterval
    let currentStreakDays: Int
    let projectSlices: [ProjectFocusSlice]
    let recentSessions: [TodaySessionItem]
}

struct FocusInsightsReport: Sendable {
    let today: TodayFocusSnapshot
    let totalPeriodSeconds: TimeInterval
    let deepWorkSeconds: TimeInterval
    let deepWorkRatio: Double
    let sessionCount: Int
    let averageSessionSeconds: TimeInterval
    let peakHourLabel: String?
    let peakWeekdayLabel: String?
    let weeklyTrend: [WeeklyTrendPoint]
    let heatmap: [PeakHourCell]
    let estimateAccuracy: EstimateAccuracySummary
    let projectBreakdown: [ProjectFocusSlice]
}

enum FocusInsightsCalculator {
    static let deepWorkThresholdSeconds: TimeInterval = 25 * 60
    static let weekdayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    struct SessionInput: Sendable {
        let id: UUID
        let taskID: UUID?
        let taskTitle: String
        let projectID: UUID?
        let projectName: String
        let projectColorHex: String
        let startTime: Date
        let endTime: Date?
        let durationSeconds: TimeInterval
        let isRunning: Bool
    }

    struct TaskInput: Sendable {
        let id: UUID
        let title: String
        let projectColorHex: String
        let estimatedMinutes: Int
        let actualSeconds: TimeInterval
        let isCompleted: Bool
        let completedAt: Date?
        let isIncludedInToday: Bool
        let isArchived: Bool
    }

    static func compute(
        sessions: [SessionInput],
        tasks: [TaskInput],
        dailyGoalMinutes: Int,
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> FocusInsightsReport {
        let validSessions = sessions.filter { $0.startTime <= referenceDate && $0.durationSeconds > 0 }
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? referenceDate
        let goalSeconds = TimeInterval(max(15, dailyGoalMinutes) * 60)

        // Today snapshot
        let todaySessions = validSessions.filter { $0.startTime >= startOfToday && $0.startTime < tomorrowStart }
        let todayTracked = todaySessions.reduce(0) { $0 + $1.durationSeconds }
        let todayDeep = todaySessions
            .filter { $0.durationSeconds >= deepWorkThresholdSeconds }
            .reduce(0) { $0 + $1.durationSeconds }
        let todayLongest = todaySessions.map(\.durationSeconds).max() ?? 0
        let completedTodayCount = tasks.filter { task in
            guard !task.isArchived, task.isCompleted, let completedAt = task.completedAt else { return false }
            return completedAt >= startOfToday && completedAt < tomorrowStart
        }.count
        let remainingTodayCount = tasks.filter { !$0.isArchived && !$0.isCompleted && $0.isIncludedInToday }.count
        let streakDays = computeStreakDays(sessions: validSessions, referenceDate: referenceDate, calendar: calendar)

        let todaySnapshot = TodayFocusSnapshot(
            trackedSeconds: todayTracked,
            goalSeconds: goalSeconds,
            goalProgress: min(1.0, todayTracked / goalSeconds),
            deepWorkSeconds: todayDeep,
            deepWorkRatio: todayTracked > 0 ? (todayDeep / todayTracked) : 0,
            completedTodayCount: completedTodayCount,
            remainingTodayCount: remainingTodayCount,
            sessionCount: todaySessions.count,
            longestSessionSeconds: todayLongest,
            currentStreakDays: streakDays,
            projectSlices: computeProjectSlices(from: todaySessions),
            recentSessions: todaySessions
                .sorted { $0.startTime > $1.startTime }
                .map { session in
                    TodaySessionItem(
                        id: session.id,
                        taskID: session.taskID,
                        taskTitle: session.taskTitle,
                        projectName: session.projectName,
                        projectColorHex: session.projectColorHex,
                        startTime: session.startTime,
                        endTime: session.endTime,
                        durationSeconds: session.durationSeconds,
                        isDeepWork: session.durationSeconds >= deepWorkThresholdSeconds,
                        isRunning: session.isRunning
                    )
                }
        )

        // Overall / period stats (last 8 weeks)
        let currentWeekStart = startOfWeek(for: referenceDate, calendar: calendar)
        let eightWeeksStart = calendar.date(byAdding: .weekOfYear, value: -7, to: currentWeekStart) ?? startOfToday
        let periodSessions = validSessions.filter { $0.startTime >= eightWeeksStart }

        let totalPeriod = periodSessions.reduce(0) { $0 + $1.durationSeconds }
        let periodDeep = periodSessions
            .filter { $0.durationSeconds >= deepWorkThresholdSeconds }
            .reduce(0) { $0 + $1.durationSeconds }
        let averageSession = periodSessions.isEmpty ? 0 : (totalPeriod / Double(periodSessions.count))

        // Weekly trend (8 buckets)
        let weekFormatter = DateFormatter()
        weekFormatter.locale = Locale(identifier: "en_US_POSIX")
        weekFormatter.dateFormat = "MMM d"
        let weeklyTrend: [WeeklyTrendPoint] = (0..<8).compactMap { offset in
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: offset - 7, to: currentWeekStart),
                  let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) else {
                return nil
            }
            let bucketSessions = validSessions.filter { $0.startTime >= weekStart && $0.startTime < weekEnd }
            let bucketTotal = bucketSessions.reduce(0) { $0 + $1.durationSeconds }
            let bucketDeep = bucketSessions
                .filter { $0.durationSeconds >= deepWorkThresholdSeconds }
                .reduce(0) { $0 + $1.durationSeconds }
            let completed = tasks.filter { task in
                guard !task.isArchived, task.isCompleted, let completedAt = task.completedAt else { return false }
                return completedAt >= weekStart && completedAt < weekEnd
            }.count

            return WeeklyTrendPoint(
                weekStart: weekStart,
                label: offset == 7 ? "Now" : weekFormatter.string(from: weekStart),
                totalSeconds: bucketTotal,
                deepWorkSeconds: bucketDeep,
                sessionCount: bucketSessions.count,
                tasksCompleted: completed
            )
        }

        // Peak hours 7x24 heatmap
        var matrix = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var hourTotals = Array(repeating: 0.0, count: 24)
        var dayTotals = Array(repeating: 0.0, count: 7)

        for session in periodSessions {
            let weekday = calendar.component(.weekday, from: session.startTime) // 1=Sun .. 7=Sat
            let dayIndex = (weekday + 5) % 7 // 0=Mon .. 6=Sun
            let hour = calendar.component(.hour, from: session.startTime)
            if (0..<7).contains(dayIndex) && (0..<24).contains(hour) {
                matrix[dayIndex][hour] += session.durationSeconds
                hourTotals[hour] += session.durationSeconds
                dayTotals[dayIndex] += session.durationSeconds
            }
        }

        let maxCell = matrix.flatMap { $0 }.max() ?? 0
        var heatmap: [PeakHourCell] = []
        heatmap.reserveCapacity(7 * 24)
        for day in 0..<7 {
            for hour in 0..<24 {
                let value = matrix[day][hour]
                heatmap.append(
                    PeakHourCell(
                        dayIndex: day,
                        hour: hour,
                        totalSeconds: value,
                        intensity: maxCell > 0 ? min(1.0, value / maxCell) : 0
                    )
                )
            }
        }

        let peakHourLabel: String? = {
            guard let maxHour = hourTotals.enumerated().max(by: { $0.element < $1.element }),
                  maxHour.element > 0 else { return nil }
            return formatHourRange(maxHour.offset)
        }()

        let peakWeekdayLabel: String? = {
            guard let maxDay = dayTotals.enumerated().max(by: { $0.element < $1.element }),
                  maxDay.element > 0 else { return nil }
            return weekdayLabels[maxDay.offset]
        }()

        // Estimate accuracy
        let estimateAccuracy = computeEstimateAccuracy(from: tasks)

        return FocusInsightsReport(
            today: todaySnapshot,
            totalPeriodSeconds: totalPeriod,
            deepWorkSeconds: periodDeep,
            deepWorkRatio: totalPeriod > 0 ? (periodDeep / totalPeriod) : 0,
            sessionCount: periodSessions.count,
            averageSessionSeconds: averageSession,
            peakHourLabel: peakHourLabel,
            peakWeekdayLabel: peakWeekdayLabel,
            weeklyTrend: weeklyTrend,
            heatmap: heatmap,
            estimateAccuracy: estimateAccuracy,
            projectBreakdown: computeProjectSlices(from: periodSessions)
        )
    }

    private static func computeProjectSlices(from sessions: [SessionInput]) -> [ProjectFocusSlice] {
        var totals: [String: (name: String, colorHex: String, duration: TimeInterval)] = [:]
        var grandTotal: TimeInterval = 0

        for session in sessions {
            let key = session.projectID?.uuidString ?? "inbox"
            let current = totals[key]
            totals[key] = (
                name: session.projectName,
                colorHex: session.projectColorHex,
                duration: (current?.duration ?? 0) + session.durationSeconds
            )
            grandTotal += session.durationSeconds
        }

        return totals
            .map { key, value in
                ProjectFocusSlice(
                    id: key,
                    name: value.name,
                    colorHex: value.colorHex,
                    totalSeconds: value.duration,
                    share: grandTotal > 0 ? value.duration / grandTotal : 0
                )
            }
            .sorted { $0.totalSeconds > $1.totalSeconds }
    }

    private static func computeEstimateAccuracy(from tasks: [TaskInput]) -> EstimateAccuracySummary {
        let candidates = tasks
            .filter { !$0.isArchived && $0.estimatedMinutes > 0 && $0.actualSeconds >= 60 }
            .map { task in
                TaskEstimateComparison(
                    id: task.id,
                    title: task.title,
                    projectColorHex: task.projectColorHex,
                    estimatedSeconds: TimeInterval(task.estimatedMinutes * 60),
                    actualSeconds: task.actualSeconds
                )
            }
            .sorted { $0.actualSeconds > $1.actualSeconds }

        guard !candidates.isEmpty else {
            return EstimateAccuracySummary(
                evaluatedCount: 0,
                averageAccuracyPercent: nil,
                onTrackCount: 0,
                underestimatedCount: 0,
                overestimatedCount: 0,
                comparisons: []
            )
        }

        var onTrack = 0
        var under = 0
        var over = 0
        var accuracySum = 0.0

        for item in candidates {
            let ratio = item.accuracyRatio
            if ratio > 1.15 {
                under += 1
            } else if ratio < 0.85 {
                over += 1
            } else {
                onTrack += 1
            }
            let error = abs(item.actualSeconds - item.estimatedSeconds) / max(item.estimatedSeconds, item.actualSeconds)
            accuracySum += max(0, 1.0 - error) * 100.0
        }

        return EstimateAccuracySummary(
            evaluatedCount: candidates.count,
            averageAccuracyPercent: accuracySum / Double(candidates.count),
            onTrackCount: onTrack,
            underestimatedCount: under,
            overestimatedCount: over,
            comparisons: Array(candidates.prefix(6))
        )
    }

    private static func computeStreakDays(
        sessions: [SessionInput],
        referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        let activeDays = Set(sessions.map { calendar.startOfDay(for: $0.startTime) })
        let today = calendar.startOfDay(for: referenceDate)
        var cursor = activeDays.contains(today)
            ? today
            : (calendar.date(byAdding: .day, value: -1, to: today) ?? today)

        var streak = 0
        while activeDays.contains(cursor) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    private static func startOfWeek(for date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let daysFromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: day) ?? day
    }

    static func formatHourRange(_ hour: Int) -> String {
        let start = hourLabel(hour)
        let end = hourLabel((hour + 1) % 24)
        return "\(start) – \(end)"
    }

    static func hourLabel(_ hour: Int) -> String {
        let normalized = ((hour % 24) + 24) % 24
        if normalized == 0 { return "12a" }
        if normalized == 12 { return "12p" }
        if normalized < 12 { return "\(normalized)a" }
        return "\(normalized - 12)p"
    }
}
