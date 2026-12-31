import SwiftData
import SwiftUI

@main
struct ZeroInApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private let persistenceController: PersistenceController
    @State private var timerEngine: TimerEngine
    @State private var autoTrackingService: AutoTrackingService
    @State private var themeManager = ThemeManager.shared
    @State private var updateService = UpdateService.shared

    init() {
        let controller = PersistenceController.shared
        self.persistenceController = controller

        let engine = TimerEngine(
            modelContext: controller.container.mainContext,
            notificationService: NotificationService.shared
        )
        engine.recoverOrphanSessionsIfNeeded()
        engine.archiveStaleTasksIfNeeded()
        _timerEngine = State(initialValue: engine)

        let autoTracker = AutoTrackingService(
            modelContext: controller.container.mainContext,
            timerEngine: engine
        )
        autoTracker.startIfEnabled()
        _autoTrackingService = State(initialValue: autoTracker)
    }

    var body: some Scene {
        Window("ZeroIn", id: "main") {
            MainWindowView()
                .environment(timerEngine)
                .environment(autoTrackingService)
                .environment(themeManager)
                .environment(updateService)
                .modelContainer(persistenceController.container)
                .preferredColorScheme(themeManager.appearanceMode.colorScheme)
                .tint(themeManager.accentColor)
                .sheet(isPresented: $updateService.isUpdateSheetPresented) {
                    UpdateSheetView()
                        .environment(themeManager)
                        .environment(updateService)
                }
                .onAppear {
                    themeManager.applySystemWindowAppearance()
                    appDelegate.configureMenuBar(
                        timerEngine: timerEngine,
                        autoTrackingService: autoTrackingService,
                        themeManager: themeManager,
                        modelContainer: persistenceController.container,
                        openMainWindow: openMainWindow,
                        openSettings: openSettingsWindow
                    )
                    appDelegate.showDockIconIfNeeded()
                    updateService.checkOnLaunchIfNeeded()
                    NotificationService.shared.observeModelChanges(container: persistenceController.container)
                    NotificationService.shared.refreshMorningDigest(using: persistenceController.container)
                    NotificationService.shared.refreshTimeBlockReminders(using: persistenceController.container)
                    BackupService.shared.backupIfNeeded(container: persistenceController.container)
                    WidgetSyncService.shared.observe(container: persistenceController.container, timerEngine: timerEngine)
                }
                .onOpenURL { url in
                    handleWidgetURL(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    openMainWindow()
                    Task {
                        await updateService.checkForUpdates(userInitiated: true)
                    }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Main Window") {
                    openMainWindow()
                }
                .keyboardShortcut("0", modifiers: [.command])
            }
        }

        Settings {
            SettingsView()
                .environment(timerEngine)
                .environment(autoTrackingService)
                .environment(themeManager)
                .environment(updateService)
                .preferredColorScheme(themeManager.appearanceMode.colorScheme)
                .tint(themeManager.accentColor)
                .onAppear {
                    appDelegate.showDockIconIfNeeded()
                }
        }
    }

    private func openMainWindow() {
        appDelegate.showDockIconIfNeeded()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openSettingsWindow() {
        appDelegate.showDockIconIfNeeded()
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handleWidgetURL(_ url: URL) {
        guard let command = WidgetCommand.parse(url: url) else { return }
        let context = persistenceController.container.mainContext

        switch command {
        case .openToday:
            timerEngine.pendingOpenTabRawValue = BentoWorkspaceTab.focusToday.rawValue
            openMainWindow()
        case .openInsights:
            timerEngine.pendingOpenTabRawValue = BentoWorkspaceTab.insights.rawValue
            openMainWindow()
        case .newTask:
            timerEngine.pendingOpenNewTask = true
            openMainWindow()
        case .toggleActive:
            timerEngine.toggleActiveOrLastTask()
            WidgetSyncService.shared.syncNow()
        case .toggleTask(let id):
            let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
            if let task = (try? context.fetch(descriptor))?.first {
                timerEngine.toggle(task: task)
                WidgetSyncService.shared.syncNow()
            }
        case .completeTask(let id):
            let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
            if let task = (try? context.fetch(descriptor))?.first {
                timerEngine.toggleCompletion(for: task)
                WidgetSyncService.shared.syncNow()
            }
        case .openTask(let id):
            timerEngine.pendingOpenTaskID = id
            openMainWindow()
        }
    }
}
