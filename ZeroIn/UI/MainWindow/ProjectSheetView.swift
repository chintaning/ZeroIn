import SwiftUI

struct ProjectSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(ThemeManager.self) private var themeManager

    let existingProject: Project?

    @State private var name: String
    @State private var colorHex: String
    @FocusState private var isNameFocused: Bool

    init(project: Project? = nil) {
        self.existingProject = project
        _name = State(initialValue: project?.name ?? "")
        _colorHex = State(initialValue: project?.colorHex ?? ProjectPalette.defaultHex)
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

                // Name Bento Card
                VStack(alignment: .leading, spacing: 8) {
                    Text("NAME")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.tertiary)

                    HStack(spacing: 9) {
                        Circle()
                            .fill(Color(hex: colorHex))
                            .frame(width: 10, height: 10)
                            .animation(.snappy(duration: 0.18), value: colorHex)

                        TextField("Project name...", text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .focused($isNameFocused)
                            .onSubmit {
                                if canSave { save() }
                            }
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

                // Color Picker Bento Card
                VStack(alignment: .leading, spacing: 10) {
                    Text("COLOR")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.tertiary)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                        ForEach(ProjectPalette.options) { option in
                            let isSelected = colorHex == option.hex
                            Button {
                                withAnimation(.snappy(duration: 0.18)) {
                                    colorHex = option.hex
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: option.hex))
                                        .frame(width: 24, height: 24)
                                        .scaleEffect(isSelected ? 0.92 : 1.0)
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.primary, lineWidth: 2)
                                            .frame(width: 30, height: 30)
                                    }
                                }
                                .frame(width: 32, height: 32)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(option.name)
                        }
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
        .frame(width: 340)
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

        if let existingProject {
            existingProject.name = trimmed
            existingProject.colorHex = colorHex
            timerEngine.saveContext()
        } else {
            timerEngine.createProject(name: trimmed, colorHex: colorHex)
        }
        dismiss()
    }
}
