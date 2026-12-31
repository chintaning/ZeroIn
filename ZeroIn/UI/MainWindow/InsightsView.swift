import Charts
import SwiftData
import SwiftUI

struct InsightsView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    @Query(sort: [SortDescriptor(\TaskItem.createdAt, order: .reverse)])
    private var allTasks: [TaskItem]

    let onOpenToday: () -> Void

    @State private var showingTodayDataSheet = false
    @State private var hoveredCell: PeakHourCell?
    @State private var hoveredWeek: WeeklyTrendPoint?

    private var report: FocusInsightsReport {
        let now = timerEngine.currentTime
        let sessionInputs = allSessions.map { session in
            let project = session.task?.project
            return FocusInsightsCalculator.SessionInput(
                id: session.id,
                taskID: session.task?.id,
                taskTitle: session.task?.title ?? "Untitled Task",
                projectID: project?.id,
                projectName: project?.name ?? "Inbox",
                projectColorHex: project?.colorHex ?? "#64748B",
                startTime: session.startTime,
                endTime: session.endTime,
                durationSeconds: session.elapsedDuration(at: session.isRunning ? now : .now),
                isRunning: session.isRunning
            )
        }

        let taskInputs = allTasks.map { task in
            FocusInsightsCalculator.TaskInput(
                id: task.id,
                title: task.title,
                projectColorHex: task.project?.colorHex ?? "#64748B",
                estimatedMinutes: task.estimatedMinutes,
                actualSeconds: task.totalDuration(at: now),
                isCompleted: task.isCompleted,
                completedAt: task.completedAt,
                isIncludedInToday: task.isIncludedInToday,
                isArchived: task.isArchived
            )
        }

        return FocusInsightsCalculator.compute(
            sessions: sessionInputs,
            tasks: taskInputs,
            dailyGoalMinutes: timerEngine.dailyGoalMinutes,
            referenceDate: now
        )
    }

    var body: some View {
        let currentReport = report
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                todayProgressHeroCard(currentReport.today)

                // KPI Summary Row
                HStack(spacing: 14) {
                    kpiCard(
                        title: "DEEP-WORK RATIO",
                        value: "\(Int((currentReport.deepWorkRatio * 100).rounded()))%",
                        subtitle: "\(TimeFormatting.formatCompact(currentReport.deepWorkSeconds)) in 25m+ sessions",
                        symbol: "brain.head.profile"
                    )

                    kpiCard(
                        title: "ESTIMATE ACCURACY",
                        value: currentReport.estimateAccuracy.averageAccuracyPercent.map { "\(Int($0.rounded()))%" } ?? "—",
                        subtitle: currentReport.estimateAccuracy.evaluatedCount > 0
                            ? "\(currentReport.estimateAccuracy.evaluatedCount) estimated task\(currentReport.estimateAccuracy.evaluatedCount == 1 ? "" : "s")"
                            : "Add estimates to track accuracy",
                        symbol: "target"
                    )

                    kpiCard(
                        title: "PEAK FOCUS",
                        value: currentReport.peakHourLabel ?? "—",
                        subtitle: currentReport.peakWeekdayLabel.map { "Strongest on \($0) · avg \(TimeFormatting.formatCompact(currentReport.averageSessionSeconds))" }
                            ?? "Track a few sessions to unlock",
                        symbol: "flame"
                    )
                }

                // Weekly Trend Chart + Project Breakdown
                HStack(alignment: .top, spacing: 14) {
                    weeklyTrendCard(currentReport.weeklyTrend)
                        .frame(maxWidth: .infinity)

                    projectDistributionCard(currentReport.projectBreakdown)
                        .frame(width: 280)
                }

                // Peak Focus Hours Heatmap
                peakHoursHeatmapCard(currentReport.heatmap)

                // Estimate vs Actual Accuracy Breakdown
                if !currentReport.estimateAccuracy.comparisons.isEmpty {
                    estimateAccuracyCard(currentReport.estimateAccuracy)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, timerEngine.activeTask != nil ? 90 : 28)
        }
        .sheet(isPresented: $showingTodayDataSheet) {
            TodayDataSheetView(
                snapshot: currentReport.today,
                tasks: allTasks.filter { !$0.isArchived && ($0.isIncludedInToday || isCompletedToday($0)) },
                onOpenTodayBoard: {
                    showingTodayDataSheet = false
                    onOpenToday()
                }
            )
        }
    }

    private func isCompletedToday(_ task: TaskItem) -> Bool {
        guard task.isCompleted, let completedAt = task.completedAt else { return false }
        return Calendar.current.isDateInToday(completedAt)
    }

    // MARK: - Today's Progress Hero (Clickable -> Brings up Today's Data)

    private func todayProgressHeroCard(_ today: TodayFocusSnapshot) -> some View {
        Button {
            showingTodayDataSheet = true
        } label: {
            HStack(spacing: 20) {
                // Progress Ring
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.10), lineWidth: 9)
                    Circle()
                        .trim(from: 0, to: max(0.02, today.goalProgress))
                        .stroke(
                            themeManager.accentFill(for: colorScheme),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(ZeroInMotion.easeInCubic, value: today.goalProgress)

                    VStack(spacing: 1) {
                        Text("\(Int((today.goalProgress * 100).rounded()))%")
                            .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                        Text("GOAL")
                            .font(.system(size: 8.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 82, height: 82)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("TODAY'S PROGRESS")
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        if today.currentStreakDays > 0 {
                            Label("\(today.currentStreakDays)d streak", systemImage: "flame.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(TimeFormatting.formatCompact(today.trackedSeconds))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        Text("of \(TimeFormatting.formatCompact(today.goalSeconds)) goal")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 14) {
                        Label("\(today.completedTodayCount) done", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Label("\(today.remainingTodayCount) left", systemImage: "circle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Label("\(today.sessionCount) session\(today.sessionCount == 1 ? "" : "s")", systemImage: "clock")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if today.trackedSeconds > 0 {
                            Label("\(Int((today.deepWorkRatio * 100).rounded()))% deep", systemImage: "brain")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !today.projectSlices.isEmpty {
                        GeometryReader { geo in
                            HStack(spacing: 2) {
                                ForEach(today.projectSlices) { slice in
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(Color(hex: slice.colorHex))
                                        .frame(width: max(4, geo.size.width * slice.share))
                                }
                            }
                        }
                        .frame(height: 5)
                        .clipShape(Capsule())
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 4) {
                        Text("View Today's Data")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))

                    Text("Click for full breakdown")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .fill(ZeroInUI.bentoSurface(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.heroCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Click to open Today's tracked data and breakdown")
    }

    // MARK: - KPI Cards

    private func kpiCard(title: String, value: String, subtitle: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    // MARK: - Weekly Trend Chart

    private func weeklyTrendCard(_ points: [WeeklyTrendPoint]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WEEKLY FOCUS TREND")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    if let hoveredWeek {
                        Text("\(hoveredWeek.label): \(TimeFormatting.formatCompact(hoveredWeek.totalSeconds)) · \(TimeFormatting.formatCompact(hoveredWeek.deepWorkSeconds)) deep · \(hoveredWeek.tasksCompleted) done")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                    } else {
                        Text("Last 8 weeks (total vs deep work)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    legendDot(color: Color.primary.opacity(0.28), label: "Total")
                    legendDot(color: themeManager.accentFill(for: colorScheme), label: "Deep Work")
                }
            }

            Chart(points) { point in
                BarMark(
                    x: .value("Week", point.label),
                    y: .value("Hours", point.totalSeconds / 3600.0)
                )
                .foregroundStyle(Color.primary.opacity(0.22))
                .cornerRadius(5)

                BarMark(
                    x: .value("Week", point.label),
                    y: .value("Deep Hours", point.deepWorkSeconds / 3600.0)
                )
                .foregroundStyle(themeManager.accentFill(for: colorScheme))
                .cornerRadius(5)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let hours = value.as(Double.self) {
                            Text("\(Int(hours))h")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                if let label: String = proxy.value(atX: location.x) {
                                    hoveredWeek = points.first(where: { $0.label == label })
                                }
                            case .ended:
                                hoveredWeek = nil
                            }
                        }
                }
            }
            .frame(height: 180)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - Project Distribution

    private func projectDistributionCard(_ slices: [ProjectFocusSlice]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PROJECT SHARE (8W)")
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            if slices.isEmpty {
                Text("No tracked sessions yet.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else {
                VStack(spacing: 10) {
                    ForEach(slices.prefix(6)) { slice in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: slice.colorHex))
                                    .frame(width: 7, height: 7)
                                Text(slice.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text(TimeFormatting.formatCompact(slice.totalSeconds))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(Color(hex: slice.colorHex))
                                        .frame(width: max(4, geo.size.width * slice.share))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(minHeight: 220, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    // MARK: - Peak Focus Hours Heatmap

    private func peakHoursHeatmapCard(_ cells: [PeakHourCell]) -> some View {
        let groupedByDay = Dictionary(grouping: cells, by: \.dayIndex)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PEAK FOCUS HOURS")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    if let hoveredCell {
                        let dayName = FocusInsightsCalculator.weekdayLabels[hoveredCell.dayIndex]
                        let range = FocusInsightsCalculator.formatHourRange(hoveredCell.hour)
                        Text("\(dayName) \(range): \(hoveredCell.totalSeconds > 0 ? TimeFormatting.formatCompact(hoveredCell.totalSeconds) : "No sessions")")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                    } else {
                        Text("Intensity by day of week and hour (last 8 weeks)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                HStack(spacing: 3) {
                    Text("Less").font(.caption2).foregroundStyle(.tertiary)
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(heatmapColor(intensity: level))
                            .frame(width: 10, height: 10)
                    }
                    Text("More").font(.caption2).foregroundStyle(.tertiary)
                }
            }

            VStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { dayIndex in
                    let rowCells = (groupedByDay[dayIndex] ?? []).sorted { $0.hour < $1.hour }
                    HStack(spacing: 4) {
                        Text(FocusInsightsCalculator.weekdayLabels[dayIndex])
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .leading)

                        HStack(spacing: 3) {
                            ForEach(rowCells) { cell in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(heatmapColor(intensity: cell.intensity))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 16)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .strokeBorder(hoveredCell?.id == cell.id ? Color.primary.opacity(0.6) : .clear, lineWidth: 1)
                                    )
                                    .onHover { hovering in
                                        hoveredCell = hovering ? cell : (hoveredCell?.id == cell.id ? nil : hoveredCell)
                                    }
                            }
                        }
                    }
                }

                // Hour axis labels
                HStack(spacing: 4) {
                    Spacer().frame(width: 28)
                    HStack {
                        ForEach([0, 3, 6, 9, 12, 15, 18, 21], id: \.self) { hour in
                            Text(FocusInsightsCalculator.hourLabel(hour))
                                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.tertiary)
                            if hour != 21 { Spacer() }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private func heatmapColor(intensity: Double) -> Color {
        if intensity <= 0.001 {
            return Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.06)
        }
        let base: Color = colorScheme == .dark ? .white : Color(hex: "#111827")
        return base.opacity(0.18 + (0.78 * intensity))
    }

    // MARK: - Estimate vs Actual

    private func estimateAccuracyCard(_ summary: EstimateAccuracySummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ESTIMATED VS. ACTUAL")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 8) {
                    accuracyBadge(count: summary.onTrackCount, label: "On Track")
                    accuracyBadge(count: summary.underestimatedCount, label: "Under")
                    accuracyBadge(count: summary.overestimatedCount, label: "Over")
                }
            }

            VStack(spacing: 10) {
                ForEach(summary.comparisons) { item in
                    let maxSeconds = max(item.estimatedSeconds, item.actualSeconds, 60)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: item.projectColorHex))
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text("Est \(TimeFormatting.formatCompact(item.estimatedSeconds))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Text("Act \(TimeFormatting.formatCompact(item.actualSeconds))")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.primary)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 6)
                                Capsule()
                                    .fill(Color.primary.opacity(0.24))
                                    .frame(width: max(4, geo.size.width * (item.estimatedSeconds / maxSeconds)), height: 6)
                                Capsule()
                                    .fill(themeManager.accentFill(for: colorScheme))
                                    .frame(width: max(4, geo.size.width * (item.actualSeconds / maxSeconds)), height: 4)
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    private func accuracyBadge(count: Int, label: String) -> some View {
        Text("\(count) \(label)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - Today's Data Drilldown Sheet

struct TodayDataSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let snapshot: TodayFocusSnapshot
    let tasks: [TaskItem]
    let onOpenTodayBoard: () -> Void

    private var completedTasks: [TaskItem] {
        tasks.filter(\.isCompleted)
    }

    private var remainingTasks: [TaskItem] {
        tasks.filter { !$0.isCompleted }
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(themeManager.accentFill(for: colorScheme))
                            .frame(width: 30, height: 30)
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Today's Focus Data")
                            .font(.system(.headline, design: .rounded).weight(.bold))
                        Text(Date.now.formatted(date: .complete, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Open Today Board") {
                    onOpenTodayBoard()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(18)

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Summary Metrics
                    HStack(spacing: 10) {
                        todayStatTile(label: "TRACKED", value: TimeFormatting.formatCompact(snapshot.trackedSeconds))
                        todayStatTile(label: "GOAL", value: "\(Int((snapshot.goalProgress * 100).rounded()))%")
                        todayStatTile(label: "DEEP WORK", value: "\(Int((snapshot.deepWorkRatio * 100).rounded()))%")
                        todayStatTile(label: "LONGEST", value: TimeFormatting.formatCompact(snapshot.longestSessionSeconds))
                    }

                    // Project Share for Today
                    if !snapshot.projectSlices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("TODAY BY PROJECT")
                                .font(.caption2.weight(.bold))
                                .tracking(0.8)
                                .foregroundStyle(.secondary)
                            ForEach(snapshot.projectSlices) { slice in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(Color(hex: slice.colorHex))
                                        .frame(width: 8, height: 8)
                                    Text(slice.name)
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Text("\(Int((slice.share * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                    Text(TimeFormatting.formatCompact(slice.totalSeconds))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                    }

                    // Sessions Today
                    VStack(alignment: .leading, spacing: 8) {
                        Text("TODAY'S SESSIONS (\(snapshot.recentSessions.count))")
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        if snapshot.recentSessions.isEmpty {
                            Text("No focus sessions logged today yet.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(snapshot.recentSessions) { session in
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color(hex: session.projectColorHex))
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(session.taskTitle)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text("\(timeFormatter.string(from: session.startTime)) – \(session.endTime.map { timeFormatter.string(from: $0) } ?? "Now") · \(session.projectName)")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    if session.isDeepWork {
                                        Text("DEEP")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    }
                                    Text(TimeFormatting.formatCompact(session.durationSeconds))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))

                    // Today Tasks Snapshot
                    HStack(alignment: .top, spacing: 10) {
                        taskGroupCard(title: "COMPLETED (\(completedTasks.count))", items: completedTasks, isDone: true)
                        taskGroupCard(title: "REMAINING (\(remainingTasks.count))", items: remainingTasks, isDone: false)
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 600, height: 540)
        .background(ZeroInUI.canvasBackground(for: colorScheme))
    }

    private func todayStatTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
    }

    private func taskGroupCard(title: String, items: [TaskItem], isDone: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.bold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
            if items.isEmpty {
                Text("None")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(items.prefix(8)) { task in
                    HStack(spacing: 6) {
                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(task.title)
                            .font(.caption)
                            .strikethrough(isDone)
                            .foregroundStyle(isDone ? .secondary : .primary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
    }
}
