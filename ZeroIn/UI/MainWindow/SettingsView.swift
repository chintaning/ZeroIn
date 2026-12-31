import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(TimerEngine.self) private var timerEngine
    @Environment(AutoTrackingService.self) private var autoTrackingService
    @Environment(ThemeManager.self) private var themeManager
    @Environment(UpdateService.self) private var updateService

    @AppStorage(NotificationService.SettingsKey.scheduleMode)
    private var modeRaw: String = MilestoneScheduleMode.every30Minutes.rawValue

    @AppStorage(NotificationService.SettingsKey.customMinutes)
    private var customMinutes: Int = 45

    @AppStorage(HotKeyService.SettingsKey.enabled)
    private var hotKeysEnabled: Bool = true

    @State private var notificationService = NotificationService.shared

    private var selectedMode: MilestoneScheduleMode {
        MilestoneScheduleMode(rawValue: modeRaw) ?? .every30Minutes
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: appearanceBinding) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Focus Timer & Daily Goal") {
                Picker("Timer Mode", selection: focusModeBinding) {
                    ForEach(FocusMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if timerEngine.focusMode == .pomodoro {
                    HStack(spacing: 6) {
                        Text("Presets")
                        Spacer()
                        ForEach(PomodoroPreset.allCases) { preset in
                            Button(preset.label) {
                                timerEngine.applyPomodoroPreset(preset)
                            }
                            .controlSize(.small)
                        }
                    }

                    Stepper(
                        "Pomodoro sprint: \(timerEngine.pomodoroMinutes) minutes",
                        value: pomodoroMinutesBinding,
                        in: 5...90,
                        step: 5
                    )

                    Stepper(
                        "Short break: \(timerEngine.shortBreakMinutes) minutes",
                        value: shortBreakMinutesBinding,
                        in: 1...30,
                        step: 1
                    )

                    Stepper(
                        "Long break: \(timerEngine.longBreakMinutes) minutes",
                        value: longBreakMinutesBinding,
                        in: 5...60,
                        step: 5
                    )

                    Toggle("Auto-start break when sprint ends", isOn: autoStartBreakBinding)
                }

                Stepper(
                    timerEngine.dailyGoalMinutes > 0
                        ? "Daily focus goal: \(TimeFormatting.formatCompact(TimeInterval(timerEngine.dailyGoalMinutes * 60)))"
                        : "Daily focus goal: Off",
                    value: dailyGoalMinutesBinding,
                    in: 0...720,
                    step: 30
                )
            }

            Section("Automatic App Tracking") {
                Toggle("Auto tracking", isOn: autoTrackingEnabledBinding)

                Stepper(
                    "Idle cutoff: \(autoTrackingService.idleLimitMinutes) min",
                    value: idleLimitBinding,
                    in: 1...60,
                    step: 1
                )
                .disabled(!autoTrackingService.isEnabled)

                Toggle("1-Click Assign to Task", isOn: assignToTaskBinding)

                Toggle("Track window titles", isOn: windowTitleTrackingBinding)

                if autoTrackingService.isWindowTitleTrackingEnabled {
                    HStack {
                        Text("Accessibility Permission")
                        Spacer()
                        Text(autoTrackingService.hasAccessibilityPermission ? "Allowed" : "Not Granted")
                            .foregroundStyle(autoTrackingService.hasAccessibilityPermission ? .green : .orange)
                        if !autoTrackingService.hasAccessibilityPermission {
                            Button("Grant Access") {
                                autoTrackingService.requestAccessibilityPermission()
                            }
                            .controlSize(.small)
                        }
                        Button("Refresh") {
                            autoTrackingService.refreshAccessibilityStatus()
                        }
                        .controlSize(.small)
                    }

                    Toggle("Auto-match tasks", isOn: autoLogMatchedBinding)

                    if autoTrackingService.isAutoLogMatchedTasksEnabled {
                        Picker("When matched", selection: autoMatchModeBinding) {
                            ForEach(AutoMatchMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }

                        if autoTrackingService.autoMatchMode == .askWithNotification {
                            Picker("Wait before notifying", selection: autoMatchMinimumMinutesBinding) {
                                Text("1 minute").tag(1)
                                Text("2 minutes").tag(2)
                                Text("3 minutes").tag(3)
                                Text("5 minutes").tag(5)
                                Text("10 minutes").tag(10)
                            }
                        }
                    }
                }

                let excluded = autoTrackingService.excludedApps.sorted { $0.value < $1.value }
                if !excluded.isEmpty {
                    ForEach(excluded, id: \.key) { bundleID, appName in
                        HStack {
                            Text(appName)
                            Spacer()
                            Button("Remove") {
                                autoTrackingService.includeApp(bundleID: bundleID)
                            }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Menu("Exclude Running App...") {
                    let running = NSWorkspace.shared.runningApplications
                        .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
                    ForEach(running, id: \.processIdentifier) { app in
                        if let bundleID = app.bundleIdentifier, !autoTrackingService.isExcluded(bundleID: bundleID) {
                            Button(app.localizedName ?? bundleID) {
                                autoTrackingService.excludeApp(bundleID: bundleID, appName: app.localizedName ?? bundleID)
                            }
                        }
                    }
                }
            }

            Section("Global Hotkeys") {
                Toggle("Enable Global Hotkeys", isOn: hotKeysBinding)
                LabeledContent("Toggle Menu Bar Tray", value: "⌘ ⇧ Space")
                LabeledContent("Play / Pause Active Task", value: "⌘ ⇧ P")
            }

            Section("Milestone Notifications") {
                Picker("Focus check-in interval", selection: $modeRaw) {
                    ForEach(MilestoneScheduleMode.allCases) { mode in
                        Text(mode.displayName).tag(mode.rawValue)
                    }
                }

                if selectedMode == .customMinutes {
                    Stepper(
                        "Repeat every \(customMinutes) minutes",
                        value: $customMinutes,
                        in: 5...240,
                        step: 5
                    )
                }

                HStack {
                    Text("macOS Permission")
                    Spacer()
                    Text(permissionLabel)
                        .foregroundStyle(permissionColor)
                    if notificationService.authorizationStatus == .denied {
                        Button("Open Settings") {
                            notificationService.openSystemNotificationSettings()
                        }
                        .controlSize(.small)
                    } else if notificationService.authorizationStatus == .notDetermined {
                        Button("Enable") {
                            notificationService.requestAuthorizationIfNeeded()
                        }
                        .controlSize(.small)
                    } else {
                        Button("Send Test") {
                            notificationService.sendTestNotification()
                        }
                        .controlSize(.small)
                    }
                }

                Text("Notifications track continuous elapsed time in your current focus session and cancel automatically when you pause.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Morning Due Summary") {
                Toggle("Daily due-today notification", isOn: morningDigestEnabledBinding)

                if notificationService.morningDigestEnabled {
                    DatePicker(
                        "Morning time",
                        selection: morningDigestTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                }

                Text("Sends one notification each morning listing incomplete tasks whose due date is that day.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Scheduled Time Blocks") {
                Toggle("Notify before blocked time starts", isOn: timeBlockReminderEnabledBinding)

                if notificationService.timeBlockReminderEnabled {
                    Picker("Remind me before", selection: timeBlockLeadMinutesBinding) {
                        Text("5 minutes").tag(5)
                        Text("10 minutes").tag(10)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                    }
                }

                Text("Sends a notification before any future time block you schedule on the Calendar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Apple Intelligence") {
                Toggle(
                    "Enable AI task parsing, search & summaries",
                    isOn: Binding(
                        get: { IntelligenceService.shared.isEnabled },
                        set: { IntelligenceService.shared.isEnabled = $0 }
                    )
                )

                Text(IntelligenceService.shared.availabilityStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Updates") {
                Toggle("Automatically check for updates", isOn: autoCheckBinding)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current version: \(updateService.currentVersionString)")
                            .font(.caption)
                        if let lastChecked = updateService.lastCheckedAt {
                            Text("Last checked: \(lastChecked.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Button("Check Now") {
                        Task {
                            await updateService.checkForUpdates(userInitiated: true)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 610)
        .task {
            await notificationService.refreshAuthorizationStatus()
        }
    }

    private var appearanceBinding: Binding<AppAppearanceMode> {
        Binding(
            get: { themeManager.appearanceMode },
            set: { themeManager.appearanceMode = $0 }
        )
    }

    private var focusModeBinding: Binding<FocusMode> {
        Binding(
            get: { timerEngine.focusMode },
            set: { timerEngine.focusMode = $0 }
        )
    }

    private var pomodoroMinutesBinding: Binding<Int> {
        Binding(
            get: { timerEngine.pomodoroMinutes },
            set: { timerEngine.pomodoroMinutes = $0 }
        )
    }

    private var shortBreakMinutesBinding: Binding<Int> {
        Binding(
            get: { timerEngine.shortBreakMinutes },
            set: { timerEngine.shortBreakMinutes = $0 }
        )
    }

    private var longBreakMinutesBinding: Binding<Int> {
        Binding(
            get: { timerEngine.longBreakMinutes },
            set: { timerEngine.longBreakMinutes = $0 }
        )
    }

    private var autoStartBreakBinding: Binding<Bool> {
        Binding(
            get: { timerEngine.autoStartBreak },
            set: { timerEngine.autoStartBreak = $0 }
        )
    }

    private var dailyGoalMinutesBinding: Binding<Int> {
        Binding(
            get: { timerEngine.dailyGoalMinutes },
            set: { timerEngine.dailyGoalMinutes = $0 }
        )
    }

    private var hotKeysBinding: Binding<Bool> {
        Binding(
            get: { hotKeysEnabled },
            set: { newValue in
                hotKeysEnabled = newValue
                HotKeyService.shared.isEnabled = newValue
            }
        )
    }

    private var autoCheckBinding: Binding<Bool> {
        Binding(
            get: { updateService.autoCheckEnabled },
            set: { updateService.autoCheckEnabled = $0 }
        )
    }

    private var autoTrackingEnabledBinding: Binding<Bool> {
        Binding(
            get: { autoTrackingService.isEnabled },
            set: { autoTrackingService.isEnabled = $0 }
        )
    }

    private var idleLimitBinding: Binding<Int> {
        Binding(
            get: { autoTrackingService.idleLimitMinutes },
            set: { autoTrackingService.idleLimitMinutes = $0 }
        )
    }

    private var assignToTaskBinding: Binding<Bool> {
        Binding(
            get: { autoTrackingService.isAssignToTaskEnabled },
            set: { autoTrackingService.isAssignToTaskEnabled = $0 }
        )
    }

    private var windowTitleTrackingBinding: Binding<Bool> {
        Binding(
            get: { autoTrackingService.isWindowTitleTrackingEnabled },
            set: { newValue in
                autoTrackingService.isWindowTitleTrackingEnabled = newValue
                if newValue && !autoTrackingService.hasAccessibilityPermission {
                    autoTrackingService.requestAccessibilityPermission()
                }
            }
        )
    }

    private var autoLogMatchedBinding: Binding<Bool> {
        Binding(
            get: { autoTrackingService.isAutoLogMatchedTasksEnabled },
            set: { autoTrackingService.isAutoLogMatchedTasksEnabled = $0 }
        )
    }

    private var autoMatchModeBinding: Binding<AutoMatchMode> {
        Binding(
            get: { autoTrackingService.autoMatchMode },
            set: { autoTrackingService.autoMatchMode = $0 }
        )
    }

    private var autoMatchMinimumMinutesBinding: Binding<Int> {
        Binding(
            get: { autoTrackingService.autoMatchMinimumMinutes },
            set: { autoTrackingService.autoMatchMinimumMinutes = $0 }
        )
    }

    private var timeBlockReminderEnabledBinding: Binding<Bool> {
        Binding(
            get: { notificationService.timeBlockReminderEnabled },
            set: { newValue in
                notificationService.timeBlockReminderEnabled = newValue
                notificationService.refreshTimeBlockReminders(using: PersistenceController.shared.container)
            }
        )
    }

    private var timeBlockLeadMinutesBinding: Binding<Int> {
        Binding(
            get: { notificationService.timeBlockReminderMinutes },
            set: { newValue in
                notificationService.timeBlockReminderMinutes = newValue
                notificationService.refreshTimeBlockReminders(using: PersistenceController.shared.container)
            }
        )
    }

    private var morningDigestEnabledBinding: Binding<Bool> {
        Binding(
            get: { notificationService.morningDigestEnabled },
            set: { newValue in
                notificationService.morningDigestEnabled = newValue
                notificationService.refreshMorningDigest(using: PersistenceController.shared.container)
            }
        )
    }

    private var morningDigestTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: notificationService.morningDigestHour,
                    minute: notificationService.morningDigestMinute,
                    second: 0,
                    of: .now
                ) ?? .now
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                notificationService.morningDigestHour = components.hour ?? 9
                notificationService.morningDigestMinute = components.minute ?? 0
                notificationService.refreshMorningDigest(using: PersistenceController.shared.container)
            }
        )
    }

    private var permissionLabel: String {
        switch notificationService.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "Allowed"
        case .denied:
            return "Denied"
        case .notDetermined:
            return "Not requested"
        @unknown default:
            return "Unknown"
        }
    }

    private var permissionColor: Color {
        switch notificationService.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .green
        case .denied:
            return .red
        default:
            return .secondary
        }
    }
}
