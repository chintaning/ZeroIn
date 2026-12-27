import SwiftData
import SwiftUI

struct NewTaskSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    @Query(
        filter: #Predicate<Project> { !$0.isArchived },
        sort: [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)]
    )
    private var projects: [Project]

    let defaultProject: Project?
    let defaultToday: Bool
    let onCreated: (TaskItem) -> Void

    @State private var rawTitle = ""
    @State private var notes = ""
    @State private var selectedProjectID: UUID?
    @State private var priority: TaskPriority
    @State private var hasCustomPriority = false
    @State private var isToday: Bool
    @State private var hasDueDate = false
    @State private var dueDate = Calendar.current.startOfDay(for: .now)
    @State private var startTimer = false
    @FocusState private var isTitleFocused: Bool

    init(
        defaultProject: Project? = nil,
        defaultToday: Bool = false,
        onCreated: @escaping (TaskItem) -> Void = { _ in }
    ) {
        self.defaultProject = defaultProject
        self.defaultToday = defaultToday
        self.onCreated = onCreated
        _selectedProjectID = State(initialValue: defaultProject?.id)
        _priority = State(initialValue: defaultProject?.defaultPriority ?? .none)
        _isToday = State(initialValue: defaultToday)
    }

    private var canCreate: Bool {
        !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var selectedProject: Project? {
        projects.first(where: { $0.id == selectedProjectID })
    }

    var body: some View {
        ZStack {
            AmbientBoardBackground(gradientEndRadius: 280, bottomOpacityScale: 0.75)

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(themeManager.accentFill(for: colorScheme))
                                .frame(width: 24, height: 24)
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        }
                        Text("New Task")
                            .font(.system(.title3, design: .rounded).weight(.bold))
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
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }

                // Title & Notes Bento Card
                VStack(alignment: .leading, spacing: 10) {
                    TextField("What needs to get done? (#Project @ddmm)", text: $rawTitle)
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .focused($isTitleFocused)
                        .onSubmit {
                            if canCreate { create() }
                        }

                    Divider()
                        .opacity(0.45)

                    ZStack(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("Notes (optional)...")
                                .font(.callout)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 1)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $notes)
                            .font(.callout)
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, -5)
                            .padding(.top, -1)
                            .frame(height: 68)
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

                // Metadata Bento Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Project", systemImage: "folder")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Menu {
                            Button {
                                selectedProjectID = nil
                            } label: {
                                Label("Unassigned", systemImage: selectedProjectID == nil ? "checkmark" : "")
                            }
                            if !projects.isEmpty {
                                Divider()
                                ForEach(projects) { project in
                                    Button {
                                        selectedProjectID = project.id
                                        if !hasCustomPriority {
                                            priority = project.defaultPriority
                                        }
                                    } label: {
                                        Label(project.name, systemImage: selectedProjectID == project.id ? "checkmark" : "")
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(selectedProject?.name ?? "Unassigned")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
                            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Label("Priority", systemImage: "flag")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        HStack(spacing: 3) {
                            ForEach(TaskPriority.allCases) { level in
                                let isSelected = priority == level
                                Button {
                                    withAnimation(.snappy(duration: 0.15)) {
                                        priority = level
                                        hasCustomPriority = true
                                    }
                                } label: {
                                    Text(level.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSelected ? (level == .none ? themeManager.accentForeground(for: colorScheme) : .white) : .secondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule().fill(
                                                isSelected
                                                    ? (level == .none ? themeManager.accentFill(for: colorScheme) : level.tintColor)
                                                    : Color.clear
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Label("Focus Today", systemImage: "star.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Toggle("", isOn: $isToday)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Color.primary.opacity(0.45))
                    }

                    Divider().opacity(0.35)

                    HStack(spacing: 10) {
                        Label("Due Date", systemImage: "calendar")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        if hasDueDate {
                            StyledDatePickerPill(selection: $dueDate)
                        }

                        Toggle("", isOn: $hasDueDate.animation(.snappy(duration: 0.18)))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Color.primary.opacity(0.45))
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Label("Start Timer Immediately", systemImage: "play.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Toggle("", isOn: $startTimer)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Color.primary.opacity(0.45))
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                        .fill(ZeroInUI.bentoSurface(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                        .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
                )

                // Footer Actions
                HStack(spacing: 10) {
                    Spacer()

                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))

                    Button {
                        create()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: startTimer ? "play.fill" : "plus")
                                .font(.caption.weight(.bold))
                            Text(startTimer ? "Add & Start" : "Add Task")
                                .font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(canCreate ? themeManager.accentForeground(for: colorScheme) : .secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(
                                canCreate
                                    ? themeManager.accentFill(for: colorScheme)
                                    : Color.primary.opacity(0.12)
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
                }
            }
            .padding(20)
        }
        .frame(width: 430)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            isTitleFocused = true
        }
    }

    private func create() {
        if let task = timerEngine.createTask(
            rawInput: rawTitle,
            defaultProject: selectedProject,
            markToday: isToday,
            priority: priority,
            status: startTimer ? .inProgress : .todo,
            dueDate: hasDueDate ? dueDate : nil,
            notes: notes,
            startImmediately: startTimer
        ) {
            onCreated(task)
            dismiss()
        }
    }
}
