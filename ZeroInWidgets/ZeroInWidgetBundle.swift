import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Widget Bundle

@main
struct ZeroInWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZeroInFocusTimerWidget()
        ZeroInTodayQueueWidget()
        ZeroInDailyGoalWidget()
        ZeroInQuickPulseWidget()
    }
}

// MARK: - Shared Color Helper

private extension Color {
    init(widgetHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255
            g = Double((int >> 8) & 0xFF) / 255
            b = Double(int & 0xFF) / 255
        } else {
            r = 0.5; g = 0.5; b = 0.55
        }
        self.init(red: r, green: g, blue: b)
    }
}

@available(macOS 14.0, *)
private struct WidgetThemePalette {
    let background: Color
    let card: Color
    let primary: Color
    let secondary: Color
    let accent: Color

    static func resolve(
        _ option: WidgetThemeOption,
        projectHex: String?,
        colorScheme: ColorScheme
    ) -> WidgetThemePalette {
        let tint = projectHex.map { Color(widgetHex: $0) }
        switch option {
        case .monochromeDark:
            return WidgetThemePalette(
                background: Color(red: 0.06, green: 0.06, blue: 0.07),
                card: Color.white.opacity(0.08),
                primary: .white,
                secondary: Color.white.opacity(0.62),
                accent: .white
            )
        case .projectTint:
            let baseAccent = tint ?? (colorScheme == .dark ? .white : Color(red: 0.08, green: 0.09, blue: 0.12))
            return WidgetThemePalette(
                background: colorScheme == .dark ? Color(red: 0.07, green: 0.07, blue: 0.09) : Color(red: 0.96, green: 0.97, blue: 0.98),
                card: baseAccent.opacity(colorScheme == .dark ? 0.16 : 0.10),
                primary: colorScheme == .dark ? .white : Color(red: 0.08, green: 0.09, blue: 0.12),
                secondary: (colorScheme == .dark ? Color.white : Color.black).opacity(0.58),
                accent: baseAccent
            )
        case .adaptive:
            return WidgetThemePalette(
                background: colorScheme == .dark ? Color(red: 0.07, green: 0.07, blue: 0.08) : Color(red: 0.97, green: 0.97, blue: 0.98),
                card: (colorScheme == .dark ? Color.white : Color.black).opacity(0.07),
                primary: colorScheme == .dark ? .white : Color(red: 0.08, green: 0.09, blue: 0.12),
                secondary: (colorScheme == .dark ? Color.white : Color.black).opacity(0.58),
                accent: tint ?? (colorScheme == .dark ? .white : Color(red: 0.08, green: 0.09, blue: 0.12))
            )
        }
    }
}

// MARK: - 1. Focus Timer Widget

@available(macOS 14.0, *)
struct FocusTimerEntry: TimelineEntry {
    let date: Date
    let configuration: FocusTimerWidgetConfigIntent
    let snapshot: WidgetSnapshot
}

@available(macOS 14.0, *)
struct FocusTimerProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FocusTimerEntry {
        FocusTimerEntry(date: .now, configuration: FocusTimerWidgetConfigIntent(), snapshot: .preview)
    }

    func snapshot(for configuration: FocusTimerWidgetConfigIntent, in context: Context) async -> FocusTimerEntry {
        FocusTimerEntry(date: .now, configuration: configuration, snapshot: context.isPreview ? .preview : WidgetSnapshotStore.load())
    }

    func timeline(for configuration: FocusTimerWidgetConfigIntent, in context: Context) async -> Timeline<FocusTimerEntry> {
        let snapshot = WidgetSnapshotStore.load()
        let entry = FocusTimerEntry(date: .now, configuration: configuration, snapshot: snapshot)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: snapshot.isTimerRunning ? 1 : 15, to: .now) ?? .now.addingTimeInterval(300)
        return Timeline(entries: [entry], policy: .after(nextUpdate))
    }
}

@available(macOS 14.0, *)
struct ZeroInFocusTimerWidget: Widget {
    let kind: String = "ZeroInFocusTimerWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: FocusTimerWidgetConfigIntent.self, provider: FocusTimerProvider()) { entry in
            FocusTimerWidgetView(entry: entry)
        }
        .configurationDisplayName("Focus Timer")
        .description("Track your active task with Compact, Ring, or Detailed styles and quick play/pause.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@available(macOS 14.0, *)
struct FocusTimerWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family
    let entry: FocusTimerEntry

    var body: some View {
        let palette = WidgetThemePalette.resolve(
            entry.configuration.theme,
            projectHex: entry.configuration.showProjectColor ? entry.snapshot.activeProjectColorHex : nil,
            colorScheme: colorScheme
        )
        let snapshot = entry.snapshot

        Group {
            switch entry.configuration.style {
            case .minimalRing:
                minimalRingView(snapshot: snapshot, palette: palette)
            case .detailed:
                detailedView(snapshot: snapshot, palette: palette)
            case .compact:
                compactView(snapshot: snapshot, palette: palette)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
        .containerBackground(palette.background, for: .widget)
        .widgetURL(ZeroInWidgetConstants.commandURL(snapshot.activeTaskID.map { .openTask($0) } ?? .openToday))
    }

    private func compactView(snapshot: WidgetSnapshot, palette: WidgetThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Circle()
                        .fill(snapshot.isTimerRunning ? palette.accent : palette.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                    Text(snapshot.isTimerRunning ? (snapshot.activeProjectName ?? "FOCUSING").uppercased() : "READY")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
                Spacer()
                timerButton(isRunning: snapshot.isTimerRunning, palette: palette)
            }

            Spacer(minLength: 0)

            timerReadout(snapshot: snapshot, palette: palette, size: family == .systemSmall ? 26 : 32)

            Text(snapshot.activeTaskTitle ?? "No active task")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primary)
                .lineLimit(family == .systemSmall ? 2 : 1)
        }
    }

    private func minimalRingView(snapshot: WidgetSnapshot, palette: WidgetThemePalette) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(palette.primary.opacity(0.10), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: max(0.03, snapshot.goalProgress))
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                timerButton(isRunning: snapshot.isTimerRunning, palette: palette)
            }
            .frame(width: 68, height: 68)

            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.activeTaskTitle ?? "Start a focus session")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.primary)
                        .lineLimit(2)
                    timerReadout(snapshot: snapshot, palette: palette, size: 22)
                    Text("\(WidgetSnapshot.formatCompactDuration(snapshot.todayTrackedSeconds)) today")
                        .font(.caption2)
                        .foregroundStyle(palette.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: family == .systemSmall ? .center : .leading)
    }

    private func detailedView(snapshot: WidgetSnapshot, palette: WidgetThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(snapshot.activeProjectName ?? "ZeroIn")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Text("\(Int((snapshot.goalProgress * 100).rounded()))% goal")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.secondary)
            }

            Text(snapshot.activeTaskTitle ?? "Idle — ready to focus")
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.primary)
                .lineLimit(2)

            Spacer(minLength: 0)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    timerReadout(snapshot: snapshot, palette: palette, size: 24)
                    Text("Today: \(WidgetSnapshot.formatCompactDuration(snapshot.todayTrackedSeconds))")
                        .font(.caption2)
                        .foregroundStyle(palette.secondary)
                }
                Spacer()
                timerButton(isRunning: snapshot.isTimerRunning, palette: palette)
            }
        }
    }

    @ViewBuilder
    private func timerReadout(snapshot: WidgetSnapshot, palette: WidgetThemePalette, size: CGFloat) -> some View {
        if let start = snapshot.activeSessionStartTime, snapshot.isTimerRunning {
            if entry.configuration.preferPomodoro && snapshot.focusModeRaw == "pomodoro" {
                let target = start.addingTimeInterval(snapshot.pomodoroDurationSeconds)
                Text(target, style: .timer)
                    .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.primary)
            } else {
                Text(start, style: .timer)
                    .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.primary)
            }
        } else {
            Text(WidgetSnapshot.formatCompactDuration(snapshot.todayTrackedSeconds))
                .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.primary)
        }
    }

    private func timerButton(isRunning: Bool, palette: WidgetThemePalette) -> some View {
        Group {
            if isRunning {
                Button(intent: ToggleActiveTimerWidgetIntent()) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.background)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
            } else {
                Link(destination: ZeroInWidgetConstants.commandURL(.toggleActive)) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.background)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
            }
        }
    }
}

// MARK: - 2. Today Queue Widget

@available(macOS 14.0, *)
struct TodayQueueEntry: TimelineEntry {
    let date: Date
    let configuration: TodayQueueWidgetConfigIntent
    let snapshot: WidgetSnapshot
}

@available(macOS 14.0, *)
struct TodayQueueProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TodayQueueEntry {
        TodayQueueEntry(date: .now, configuration: TodayQueueWidgetConfigIntent(), snapshot: .preview)
    }

    func snapshot(for configuration: TodayQueueWidgetConfigIntent, in context: Context) async -> TodayQueueEntry {
        TodayQueueEntry(date: .now, configuration: configuration, snapshot: context.isPreview ? .preview : WidgetSnapshotStore.load())
    }

    func timeline(for configuration: TodayQueueWidgetConfigIntent, in context: Context) async -> Timeline<TodayQueueEntry> {
        let entry = TodayQueueEntry(date: .now, configuration: configuration, snapshot: WidgetSnapshotStore.load())
        return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(600)))
    }
}

@available(macOS 14.0, *)
struct ZeroInTodayQueueWidget: Widget {
    let kind: String = "ZeroInTodayQueueWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: TodayQueueWidgetConfigIntent.self, provider: TodayQueueProvider()) { entry in
            TodayQueueWidgetView(entry: entry)
        }
        .configurationDisplayName("Today Queue")
        .description("View and check off Today tasks with customizable density, estimates, and due labels.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@available(macOS 14.0, *)
struct TodayQueueWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family
    let entry: TodayQueueEntry

    var body: some View {
        let palette = WidgetThemePalette.resolve(entry.configuration.theme, projectHex: nil, colorScheme: colorScheme)
        let filtered = entry.snapshot.todayTasks.filter { !entry.configuration.hideCompleted || !$0.isCompleted }
        let limit = family == .systemMedium ? min(3, entry.configuration.maxTasks.count) : entry.configuration.maxTasks.count
        let visibleTasks = Array(filtered.prefix(limit))

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Today", systemImage: "star.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.primary)
                Spacer()
                Text("\(entry.snapshot.completedTodayCount)/\(entry.snapshot.totalTodayCount)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.card))
            }

            if visibleTasks.isEmpty {
                Spacer()
                Text("All clear for Today.")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                VStack(spacing: 6) {
                    ForEach(visibleTasks) { task in
                        HStack(spacing: 8) {
                            Button(intent: CompleteTaskWidgetIntent(taskID: task.id)) {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(task.isCompleted ? palette.accent : palette.secondary)
                            }
                            .buttonStyle(.plain)

                            Circle()
                                .fill(Color(widgetHex: task.projectColorHex))
                                .frame(width: 6, height: 6)

                            Text(task.title)
                                .font(.caption.weight(.medium))
                                .strikethrough(task.isCompleted)
                                .foregroundStyle(task.isCompleted ? palette.secondary : palette.primary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if entry.configuration.showEstimates && task.estimatedMinutes > 0 {
                                Text("\(task.estimatedMinutes)m")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(palette.secondary)
                            }

                            if entry.configuration.showDueLabels, let due = task.dueLabel {
                                Text(due)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(due == "Overdue" ? .red : palette.secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.card))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .containerBackground(palette.background, for: .widget)
        .widgetURL(ZeroInWidgetConstants.commandURL(.openToday))
    }
}

// MARK: - 3. Daily Focus Goal & Insights Widget

@available(macOS 14.0, *)
struct DailyGoalEntry: TimelineEntry {
    let date: Date
    let configuration: DailyGoalWidgetConfigIntent
    let snapshot: WidgetSnapshot
}

@available(macOS 14.0, *)
struct DailyGoalProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DailyGoalEntry {
        DailyGoalEntry(date: .now, configuration: DailyGoalWidgetConfigIntent(), snapshot: .preview)
    }

    func snapshot(for configuration: DailyGoalWidgetConfigIntent, in context: Context) async -> DailyGoalEntry {
        DailyGoalEntry(date: .now, configuration: configuration, snapshot: context.isPreview ? .preview : WidgetSnapshotStore.load())
    }

    func timeline(for configuration: DailyGoalWidgetConfigIntent, in context: Context) async -> Timeline<DailyGoalEntry> {
        let entry = DailyGoalEntry(date: .now, configuration: configuration, snapshot: WidgetSnapshotStore.load())
        return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(600)))
    }
}

@available(macOS 14.0, *)
struct ZeroInDailyGoalWidget: Widget {
    let kind: String = "ZeroInDailyGoalWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: DailyGoalWidgetConfigIntent.self, provider: DailyGoalProvider()) { entry in
            DailyGoalWidgetView(entry: entry)
        }
        .configurationDisplayName("Daily Focus Goal")
        .description("Track your daily goal with a Progress Ring, Linear Bar, or 7-Day Sparkline.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@available(macOS 14.0, *)
struct DailyGoalWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: DailyGoalEntry

    var body: some View {
        let palette = WidgetThemePalette.resolve(entry.configuration.theme, projectHex: nil, colorScheme: colorScheme)
        let snapshot = entry.snapshot

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("FOCUS GOAL")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.secondary)
                Spacer()
                if entry.configuration.showStreak && snapshot.currentStreakDays > 0 {
                    Label("\(snapshot.currentStreakDays)d", systemImage: "flame.fill")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.primary)
                }
            }

            switch entry.configuration.style {
            case .ring:
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(palette.primary.opacity(0.10), lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: max(0.02, snapshot.goalProgress))
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((snapshot.goalProgress * 100).rounded()))%")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(palette.primary)
                    }
                    .frame(width: 58, height: 58)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(WidgetSnapshot.formatCompactDuration(snapshot.todayTrackedSeconds))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(palette.primary)
                        Text("of \(WidgetSnapshot.formatCompactDuration(snapshot.dailyGoalSeconds))")
                            .font(.caption2)
                            .foregroundStyle(palette.secondary)
                    }
                }
            case .bar:
                Spacer(minLength: 0)
                Text(WidgetSnapshot.formatCompactDuration(snapshot.todayTrackedSeconds))
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(palette.primary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.primary.opacity(0.10))
                        Capsule()
                            .fill(palette.accent)
                            .frame(width: max(6, geo.size.width * snapshot.goalProgress))
                    }
                }
                .frame(height: 8)
                Text("\(Int((snapshot.goalProgress * 100).rounded()))% of \(WidgetSnapshot.formatCompactDuration(snapshot.dailyGoalSeconds))")
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
            case .sparkline:
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(snapshot.weeklyBars) { bar in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(palette.accent.opacity(0.25 + 0.75 * bar.progress))
                                .frame(height: max(6, 48 * bar.progress))
                            Text(bar.label)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(palette.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            if entry.configuration.showDeepWork {
                Text("\(Int((snapshot.deepWorkRatio * 100).rounded()))% deep work")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondary)
            }
        }
        .padding(14)
        .containerBackground(palette.background, for: .widget)
        .widgetURL(ZeroInWidgetConstants.commandURL(.openInsights))
    }
}

// MARK: - 4. Quick Actions & Pulse Widget

@available(macOS 14.0, *)
struct QuickPulseEntry: TimelineEntry {
    let date: Date
    let configuration: QuickPulseWidgetConfigIntent
    let snapshot: WidgetSnapshot
}

@available(macOS 14.0, *)
struct QuickPulseProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> QuickPulseEntry {
        QuickPulseEntry(date: .now, configuration: QuickPulseWidgetConfigIntent(), snapshot: .preview)
    }

    func snapshot(for configuration: QuickPulseWidgetConfigIntent, in context: Context) async -> QuickPulseEntry {
        QuickPulseEntry(date: .now, configuration: configuration, snapshot: context.isPreview ? .preview : WidgetSnapshotStore.load())
    }

    func timeline(for configuration: QuickPulseWidgetConfigIntent, in context: Context) async -> Timeline<QuickPulseEntry> {
        let entry = QuickPulseEntry(date: .now, configuration: configuration, snapshot: WidgetSnapshotStore.load())
        return Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(900)))
    }
}

@available(macOS 14.0, *)
struct ZeroInQuickPulseWidget: Widget {
    let kind: String = "ZeroInQuickPulseWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: QuickPulseWidgetConfigIntent.self, provider: QuickPulseProvider()) { entry in
            QuickPulseWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Actions")
        .description("One-click shortcuts to Today, Insights, New Task, and your active timer.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@available(macOS 14.0, *)
struct QuickPulseWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: QuickPulseEntry

    var body: some View {
        let palette = WidgetThemePalette.resolve(entry.configuration.theme, projectHex: nil, colorScheme: colorScheme)

        VStack(alignment: .leading, spacing: 8) {
            Text("ZEROIN")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(palette.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                actionTile(title: "Today", icon: "star.fill", url: ZeroInWidgetConstants.commandURL(.openToday), palette: palette)
                if entry.configuration.showInsightsButton {
                    actionTile(title: "Insights", icon: "chart.bar.fill", url: ZeroInWidgetConstants.commandURL(.openInsights), palette: palette)
                }
                if entry.configuration.showNewTaskButton {
                    actionTile(title: "New Task", icon: "plus", url: ZeroInWidgetConstants.commandURL(.newTask), palette: palette)
                }
                if entry.configuration.showTimerButton {
                    actionTile(
                        title: entry.snapshot.isTimerRunning ? "Pause" : "Focus",
                        icon: entry.snapshot.isTimerRunning ? "pause.fill" : "play.fill",
                        url: ZeroInWidgetConstants.commandURL(.toggleActive),
                        palette: palette
                    )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .containerBackground(palette.background, for: .widget)
    }

    private func actionTile(title: String, icon: String, url: URL, palette: WidgetThemePalette) -> some View {
        Link(destination: url) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primary)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.card))
        }
    }
}
