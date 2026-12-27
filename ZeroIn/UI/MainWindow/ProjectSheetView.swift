import SwiftUI

struct ProjectSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    let existingProject: Project?

    @State private var name: String
    @State private var colorHex: String
    @State private var iconName: String
    @State private var notes: String
    @State private var isPinned: Bool
    @State private var defaultPriority: TaskPriority
    @State private var autoMatchKeyword: String
    @FocusState private var isNameFocused: Bool

    init(project: Project? = nil) {
        self.existingProject = project
        _name = State(initialValue: project?.name ?? "")
        _colorHex = State(initialValue: project?.colorHex ?? ProjectPalette.defaultHex)
        _iconName = State(initialValue: project?.iconName ?? ProjectIconPalette.defaultIcon)
        _notes = State(initialValue: project?.notes ?? "")
        _isPinned = State(initialValue: project?.isPinned ?? false)
        _defaultPriority = State(initialValue: project?.defaultPriority ?? .none)
        _autoMatchKeyword = State(initialValue: project?.autoMatchKeyword ?? "")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            AmbientBoardBackground(gradientEndRadius: 240, bottomOpacityScale: 0.75)

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(themeManager.accentFill(for: colorScheme))
                                .frame(width: 24, height: 24)
                            Image(systemName: existingProject == nil ? "folder.badge.plus" : "folder")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        }
                        Text(existingProject == nil ? "New Project" : "Edit Project")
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
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }

                // Name & Description Bento Card
                VStack(alignment: .leading, spacing: 10) {
                    Text("PROJECT")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.tertiary)

                    HStack(spacing: 9) {
                        ProjectIconPickerButton(selectedIcon: $iconName)

                        TextField("Project name...", text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .focused($isNameFocused)
                            .onSubmit {
                                if canSave { save() }
                            }
                    }

                    Divider().opacity(0.4)

                    TextField("Description (optional)...", text: $notes)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.secondary)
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

                // Defaults & Pinning Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Default Priority", systemImage: "flag")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        HStack(spacing: 2) {
                            ForEach(TaskPriority.allCases) { level in
                                let isSelected = defaultPriority == level
                                Button {
                                    withAnimation(.snappy(duration: 0.15)) {
                                        defaultPriority = level
                                    }
                                } label: {
                                    Text(level.label)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(isSelected ? (level == .none ? themeManager.accentForeground(for: colorScheme) : .white) : .secondary)
                                        .padding(.horizontal, 8)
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
                        Label("Pin to Top", systemImage: "pin")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Toggle("", isOn: $isPinned)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Color.primary.opacity(0.45))
                    }

                    Divider().opacity(0.35)

                    HStack(spacing: 10) {
                        Label("Color", systemImage: "paintpalette")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Spacer()

                        HStack(spacing: 6) {
                            ForEach(ProjectPalette.options) { option in
                                let isSelected = colorHex.caseInsensitiveCompare(option.hex) == .orderedSame
                                Button {
                                    withAnimation(ZeroInMotion.fastEaseInCubic) {
                                        colorHex = option.hex
                                    }
                                } label: {
                                    Circle()
                                        .fill(Color(hex: option.hex))
                                        .frame(width: 16, height: 16)
                                        .overlay {
                                            if isSelected {
                                                Circle()
                                                    .strokeBorder(Color.white, lineWidth: 1.5)
                                                    .padding(1)
                                            }
                                        }
                                        .overlay {
                                            if isSelected {
                                                Circle()
                                                    .strokeBorder(Color(hex: option.hex), lineWidth: 1.5)
                                                    .padding(-2)
                                            }
                                        }
                                }
                                .buttonStyle(TactileButtonStyle())
                                .help(option.name)
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    AutoTagChipsEditor(
                        title: "Auto-Tag",
                        keywordString: $autoMatchKeyword,
                        placeholder: "Add app or window tag (e.g. Xcode, Client_Reel)...",
                        onCommit: {}
                    )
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
                    .contentShape(Capsule())

                    Button {
                        save()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: existingProject == nil ? "plus" : "checkmark")
                                .font(.caption.weight(.bold))
                            Text(existingProject == nil ? "Create Project" : "Save")
                                .font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(themeManager.accentFill(for: colorScheme))
                                .opacity(canSave ? 1.0 : 0.45)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                }
            }
            .padding(20)
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(themeManager.appearanceMode.colorScheme)
        .tint(themeManager.accentColor)
        .onAppear {
            isNameFocused = true
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKeyword = autoMatchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingProject {
            existingProject.name = trimmed
            existingProject.colorHex = colorHex
            existingProject.iconName = iconName
            existingProject.notes = trimmedNotes
            existingProject.isPinned = isPinned
            existingProject.defaultPriority = defaultPriority
            existingProject.autoMatchKeyword = trimmedKeyword
            timerEngine.saveContext()
        } else {
            let created = timerEngine.createProject(
                name: trimmed,
                colorHex: colorHex,
                iconName: iconName,
                notes: trimmedNotes,
                isPinned: isPinned,
                defaultPriority: defaultPriority
            )
            if !trimmedKeyword.isEmpty {
                created?.autoMatchKeyword = trimmedKeyword
                timerEngine.saveContext()
            }
        }
        dismiss()
    }
}

private struct ProjectIconPickerButton: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme

    @Binding var selectedIcon: String

    @State private var isPresented = false
    @State private var customIconInput = ""
    @State private var icons: [String] = ProjectIconPalette.allIcons

    private let columns = Array(repeating: GridItem(.fixed(32), spacing: 6), count: 6)

    var body: some View {
        Button {
            icons = ProjectIconPalette.allIcons
            isPresented.toggle()
        } label: {
            Image(systemName: selectedIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Choose project icon")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(icons, id: \.self) { symbol in
                        let isSelected = symbol == selectedIcon
                        Button {
                            selectedIcon = symbol
                            isPresented = false
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(isSelected ? themeManager.accentForeground(for: colorScheme) : .primary)
                                .frame(width: 32, height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? themeManager.accentFill(for: colorScheme) : Color.primary.opacity(0.06))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 6) {
                    TextField("SF Symbol...", text: $customIconInput)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                        .onSubmit(addCustomIcon)

                    Button("Add") {
                        addCustomIcon()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                    .disabled(customIconInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
            .frame(width: 242)
        }
    }

    private func addCustomIcon() {
        guard let added = ProjectIconPalette.addCustomIcon(customIconInput) else { return }
        icons = ProjectIconPalette.allIcons
        selectedIcon = added
        customIconInput = ""
        isPresented = false
    }
}
