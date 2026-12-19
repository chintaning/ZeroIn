import SwiftUI

struct ProjectSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TimerEngine.self) private var timerEngine

    let existingProject: Project?

    @State private var name: String
    @State private var colorHex: String

    init(project: Project? = nil) {
        self.existingProject = project
        _name = State(initialValue: project?.name ?? "")
        _colorHex = State(initialValue: project?.colorHex ?? ProjectPalette.defaultHex)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existingProject == nil ? "New Project" : "Edit Project")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Project name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if canSave { save() }
                    }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Color")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 10), count: 5), spacing: 10) {
                    ForEach(ProjectPalette.options) { option in
                        Button {
                            colorHex = option.hex
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hex: option.hex))
                                    .frame(width: 24, height: 24)
                                if colorHex == option.hex {
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: 2)
                                        .frame(width: 28, height: 28)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(option.name)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(existingProject == nil ? "Create" : "Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 300)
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
