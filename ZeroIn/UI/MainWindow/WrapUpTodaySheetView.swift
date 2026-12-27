import SwiftData
import SwiftUI

struct WrapUpTodaySheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: [SortDescriptor(\TaskItem.sortOrder), SortDescriptor(\TaskItem.createdAt)])
    private var allTasks: [TaskItem]

    @Query(sort: [SortDescriptor(\TimeSession.startTime, order: .reverse)])
    private var allSessions: [TimeSession]

    @State private var aiCoachNote: String?

    private var todayTasks: [TaskItem] {
        allTasks.filter { !$0.isArchived && $0.isIncludedInToday }
    }

    private var completedTodayCount: Int {
        todayTasks.filter(\.isCompleted).count
    }

    private var remainingTodayTasks: [TaskItem] {
        todayTasks.filter { !$0.isCompleted }
    }

    private var todayTrackedDuration: TimeInterval {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        let now = timerEngine.currentTime
        return allSessions
            .filter { $0.startTime >= startOfToday }
            .reduce(0) { $0 + $1.elapsedDuration(at: $1.isRunning ? now : .now) }
    }

    var body: some View {
        ZStack {
            AmbientBoardBackground(gradientEndRadius: 280, bottomOpacityScale: 0.7)

            VStack(alignment: .leading, spacing: 16) {
                headerRow
                summaryRow
                remainingListSection
                footerActions
            }
            .padding(20)
        }
        .frame(width: 500, height: 470)
        .preferredColorScheme(themeManager.appearanceMode.colorScheme)
        .tint(themeManager.accentColor)
    }

    private var headerRow: some View {
        HStack {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(themeManager.accentFill(for: colorScheme))
                        .frame(width: 26, height: 26)
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Wrap Up Today")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text("Review what you finished and roll over remaining tasks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    private var summaryRow: some View {
        HStack(spacing: 12) {
            summaryCard(
                title: "COMPLETED",
                value: String(format: "%02d", completedTodayCount),
                subtitle: "of \(String(format: "%02d", todayTasks.count)) today",
                inverted: false
            )

            summaryCard(
                title: "FOCUS TIME",
                value: todayTrackedDuration > 0 ? TimeFormatting.formatCompact(todayTrackedDuration) : "0m",
                subtitle: "logged today",
                inverted: true
            )

            summaryCard(
                title: "REMAINING",
                value: String(format: "%02d", remainingTodayTasks.count),
                subtitle: remainingTodayTasks.isEmpty ? "all clear" : "to roll over",
                inverted: false
            )
        }
        .task {
            guard IntelligenceService.shared.isEnabled, aiCoachNote == nil else { return }
            let completed = todayTasks.filter(\.isCompleted)
            aiCoachNote = await IntelligenceService.shared.generateDailyCoachSummary(
                completed: completed,
                remaining: remainingTodayTasks,
                totalFocus: todayTrackedDuration
            )
        }

        if let aiCoachNote, !aiCoachNote.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(aiCoachNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ZeroInUI.cardSurface(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )
        }
    }

    private func summaryCard(title: String, value: String, subtitle: String, inverted: Bool) -> some View {
        let fill = inverted ? themeManager.accentFill(for: colorScheme) : ZeroInUI.bentoSurface(for: colorScheme)
        let fg: Color = inverted ? themeManager.accentForeground(for: colorScheme) : .primary
        let subFg: Color = inverted ? fg.opacity(0.72) : .secondary

        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.bold))
                .tracking(0.7)
                .foregroundStyle(subFg)

            Text(value)
                .font(.system(size: 24, weight: .light, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
                .foregroundStyle(fg)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(subFg)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var remainingListSection: some View {
        if remainingTodayTasks.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.primary)
                Text("Everything in Today is wrapped up")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                Text("You're all clear for tomorrow.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(ZeroInUI.bentoSurface(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(remainingTodayTasks) { task in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    if let project = task.project {
                                        Label(project.name, systemImage: project.iconName)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("Unassigned")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }

                                    if let dueDate = task.dueDate {
                                        Text("•")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                        Text(dueDate.formatted(.dateTime.month(.abbreviated).day()))
                                            .font(.caption2)
                                            .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) ? .red : .secondary)
                                    }
                                }
                            }

                            Spacer(minLength: 6)

                            HStack(spacing: 6) {
                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        timerEngine.moveTaskToTomorrow(task)
                                    }
                                } label: {
                                    Label("Tomorrow", systemImage: "calendar.badge.plus")
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                                }
                                .buttonStyle(.plain)
                                .help("Move to tomorrow")

                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        timerEngine.moveTaskToBacklog(task)
                                    }
                                } label: {
                                    Label("Backlog", systemImage: "tray.and.arrow.down")
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                                }
                                .buttonStyle(.plain)
                                .help("Move back to backlog")

                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        timerEngine.toggleCompletion(for: task)
                                    }
                                } label: {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(themeManager.accentFill(for: colorScheme)))
                                }
                                .buttonStyle(.plain)
                                .help("Mark done")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(ZeroInUI.cardSurface(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                        )
                    }
                }
                .padding(2)
            }
        }
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            if !remainingTodayTasks.isEmpty {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.rollOverTodayTasks(toTomorrow: true)
                    }
                } label: {
                    Label("All to Tomorrow", systemImage: "calendar.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        timerEngine.rollOverTodayTasks(toTomorrow: false)
                    }
                } label: {
                    Text("Clear to Backlog")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button("Done") {
                dismiss()
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(themeManager.accentForeground(for: colorScheme))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
            .keyboardShortcut(.defaultAction)
        }
    }
}
