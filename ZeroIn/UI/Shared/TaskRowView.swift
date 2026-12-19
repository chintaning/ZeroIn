import SwiftUI

struct TaskRowView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    let task: TaskItem
    var showProjectBadge: Bool = true
    var isCompact: Bool = false
    var isSelected: Bool = false

    @State private var isHovered = false

    private var isRunning: Bool {
        timerEngine.isRunning(task)
    }

    private var trackedTime: TimeInterval {
        task.totalDuration(at: isRunning ? timerEngine.currentTime : .now)
    }

    private var accentColor: Color {
        if let project = task.project {
            return Color(hex: project.colorHex)
        }
        return themeManager.accentColor
    }

    var body: some View {
        HStack(spacing: isCompact ? 8 : 10) {
            Button {
                timerEngine.toggleCompletion(for: task)
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: isCompact ? 15 : 16))
                    .foregroundStyle(task.isCompleted ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(task.isCompleted ? "Mark incomplete" : "Mark complete")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if let symbol = task.priority.symbolName {
                        Image(systemName: symbol)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(task.priority.tintColor)
                    }

                    Text(task.title)
                        .font(isCompact ? .callout : .system(.callout, design: .rounded).weight(.semibold))
                        .strikethrough(task.isCompleted)
                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                        .lineLimit(1)
                }

                if !isCompact {
                    HStack(spacing: 8) {
                        StatusPill(status: task.status)

                        if showProjectBadge, let project = task.project {
                            ProjectBadge(project: project)
                        }

                        if task.isToday {
                            Label("Today", systemImage: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }

                        if let dueDate = task.dueDate {
                            Label(
                                dueDate.formatted(date: .abbreviated, time: .omitted),
                                systemImage: "calendar"
                            )
                            .font(.caption2)
                            .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) && !task.isCompleted ? .red : .secondary)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            if trackedTime > 0 || isRunning {
                Text(isRunning ? TimeFormatting.formatClock(trackedTime) : TimeFormatting.formatCompact(trackedTime))
                    .font(.caption.monospacedDigit())
                    .fontWeight(isRunning ? .semibold : .regular)
                    .foregroundStyle(isRunning ? accentColor : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isRunning ? accentColor.opacity(0.14) : Color.secondary.opacity(0.1))
                    )
            }

            Button {
                timerEngine.toggle(task: task)
            } label: {
                Image(systemName: isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isRunning ? .white : (isHovered ? .white : .secondary))
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isRunning ? accentColor : (isHovered ? accentColor : Color.primary.opacity(0.07)))
                    )
            }
            .buttonStyle(.plain)
            .help(isRunning ? "Pause timer" : (task.isCompleted ? "Reopen & start timer" : "Start timer"))
        }
        .padding(.vertical, isCompact ? 4 : 11)
        .padding(.horizontal, isCompact ? 6 : 14)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(isRunning ? accentColor.opacity(0.14) : ZeroInUI.bentoSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? themeManager.accentColor.opacity(0.85)
                        : (isRunning ? accentColor.opacity(0.5) : (isHovered ? Color.primary.opacity(0.18) : ZeroInUI.hairlineBorder)),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
