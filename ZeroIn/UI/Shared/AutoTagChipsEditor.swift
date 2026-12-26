import SwiftUI

/// Reusable monochrome tag-chip editor backed by a comma-separated `String` (e.g. `autoMatchKeyword`).
struct AutoTagChipsEditor: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    @Binding var keywordString: String
    let placeholder: String
    let onCommit: () -> Void

    @State private var draftTag = ""

    private var tags: [String] {
        keywordString
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(title, systemImage: "tag")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Return to add")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text(tag)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                Button {
                                    removeTag(tag)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                TextField(placeholder, text: $draftTag)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .onSubmit(addDraftTag)
                    .onChange(of: draftTag) { _, newValue in
                        if newValue.contains(",") {
                            addDraftTag()
                        }
                    }

                if !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add") {
                        addDraftTag()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        }
    }

    private func addDraftTag() {
        let additions = draftTag
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !additions.isEmpty else {
            draftTag = ""
            return
        }

        var updated = tags
        for item in additions {
            if !updated.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
                updated.append(item)
            }
        }
        keywordString = updated.joined(separator: ", ")
        draftTag = ""
        onCommit()
    }

    private func removeTag(_ tag: String) {
        let updated = tags.filter { $0 != tag }
        keywordString = updated.joined(separator: ", ")
        onCommit()
    }
}
