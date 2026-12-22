import SwiftUI

struct UpdateSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(UpdateService.self) private var updateService

    var body: some View {
        ZStack {
            AmbientBoardBackground(gradientEndRadius: 280, bottomOpacityScale: 0.75)

            VStack(alignment: .leading, spacing: 14) {
                headerRow
                contentCard
                footerActions
            }
            .padding(20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("ZeroIn Updates")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                Text("Current version \(updateService.currentVersionString)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
    }

    @ViewBuilder
    private var contentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch updateService.state {
            case .idle:
                Text("Click Check Now to check for a newer version of ZeroIn.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .checking:
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking for updates...")
                        .font(.callout)
                }
                .padding(.vertical, 8)

            case .upToDate(let current):
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color(hex: "#10B981"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You're up to date")
                            .font(.callout.weight(.semibold))
                        Text("ZeroIn \(current) is the latest version available.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)

            case .updateAvailable(let info):
                updateDetailsView(info: info)

            case .downloading(let info):
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Downloading ZeroIn \(info.version)...")
                            .font(.callout.weight(.semibold))
                        Text("Your tasks and time logs will be preserved.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)

            case .installing(let info):
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Installing ZeroIn \(info.version)...")
                            .font(.callout.weight(.semibold))
                        Text("Replacing the old app version and relaunching.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)

            case .unconfigured:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Update source not configured", systemImage: "gearshape")
                        .font(.callout.weight(.semibold))
                    Text("Enter a GitHub repository (e.g. owner/ZeroIn) or a JSON feed URL in Settings → Updates.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

            case .failed(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Update check failed", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .fill(ZeroInUI.cardSurface(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ZeroInUI.cardCornerRadius, style: .continuous)
                .strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func updateDetailsView(info: AppUpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Version \(info.version) is available")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                Spacer()
                if let publishedAt = info.publishedAt {
                    Text(publishedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !info.releaseNotes.isEmpty {
                ScrollView {
                    Text(info.releaseNotes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

            Text("Installing will replace the old app bundle and relaunch ZeroIn while keeping all your tasks, projects, and time logs intact.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var footerActions: some View {
        HStack(spacing: 10) {
            if case .updateAvailable(let info) = updateService.state {
                Button("Skip This Version") {
                    updateService.skipVersion(info.version)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                Spacer()

                Button("Later") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

                let lower = info.downloadURL.path.lowercased()
                let canAutoInstall = lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")
                Button {
                    Task {
                        await updateService.downloadAndInstall(info)
                    }
                } label: {
                    Text(canAutoInstall ? "Install & Relaunch" : "Download Update")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            } else if case .downloading = updateService.state {
                Spacer()
            } else if case .installing = updateService.state {
                Spacer()
            } else {
                Spacer()

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

                Button {
                    Task {
                        await updateService.checkForUpdates(userInitiated: true)
                    }
                } label: {
                    Text("Check Again")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(themeManager.accentForeground(for: colorScheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(themeManager.accentFill(for: colorScheme)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
