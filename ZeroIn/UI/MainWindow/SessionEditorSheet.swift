import SwiftUI

struct SessionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine

    enum Mode {
        case edit(TimeSession)
        case add(TaskItem)
    }

    let mode: Mode

    @State private var startTime: Date
    @State private var endTime: Date

    init(session: TimeSession) {
        self.mode = .edit(session)
        _startTime = State(initialValue: session.startTime)
        _endTime = State(initialValue: session.endTime ?? Date())
    }

    init(task: TaskItem) {
        self.mode = .add(task)
        let now = Date()
        _startTime = State(initialValue: now.addingTimeInterval(-30 * 60))
        _endTime = State(initialValue: now)
    }

    private var isValidRange: Bool {
        endTime >= startTime
    }

    private var previewDuration: TimeInterval {
        max(0, endTime.timeIntervalSince(startTime))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isEditing ? "Edit Time Session" : "Add Time Session")
                .font(.title3.weight(.semibold))

            VStack(spacing: 10) {
                HStack {
                    Text("Start")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    StyledDatePickerPill(selection: $startTime, includeTime: true)
                }
                Divider().opacity(0.35)
                HStack {
                    Text("End")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    StyledDatePickerPill(selection: $endTime, includeTime: true)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .fill(ZeroInUI.cardSurface(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                    .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
            )

            HStack {
                Text("Duration:")
                    .foregroundStyle(.secondary)
                Text(TimeFormatting.formatClock(previewDuration))
                    .font(.headline.monospacedDigit())
                Spacer()
            }

            if !isValidRange {
                Label("End time must be after or equal to start time.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!isValidRange)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private func save() {
        guard isValidRange else { return }
        switch mode {
        case .edit(let session):
            timerEngine.updateSession(session, startTime: startTime, endTime: endTime)
        case .add(let task):
            timerEngine.addManualSession(to: task, startTime: startTime, endTime: endTime)
        }
        dismiss()
    }
}
