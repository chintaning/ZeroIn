import AppKit
import Foundation
import SwiftData
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var timerEngine: TimerEngine?
    weak var autoTrackingService: AutoTrackingService?
    private(set) var menuBarController: MenuBarController?
    private(set) var spotlightController: QuickAddSpotlightController?

    private var sleepObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var windowBecomeKeyObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = self
            NotificationService.shared.registerNotificationCategories()
        }

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.timerEngine?.pause()
            }
        }

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Wait one run-loop turn so NSWindow.isVisible reflects the closed state.
                try? await Task.sleep(for: .milliseconds(50))
                self?.refreshDockVisibility()
            }
        }

        windowBecomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let window = notification.object as? NSWindow else {
                return
            }
            Task { @MainActor in
                guard Self.isStandardAppWindow(window) else { return }
                self?.showDockIconIfNeeded()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyService.shared.unregister()
        timerEngine?.pause()
        autoTrackingService?.handleAppWillTerminate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func configureMenuBar(
        timerEngine: TimerEngine,
        autoTrackingService: AutoTrackingService,
        themeManager: ThemeManager,
        modelContainer: ModelContainer,
        openMainWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) {
        self.timerEngine = timerEngine
        self.autoTrackingService = autoTrackingService
        if let menuBarController {
            menuBarController.openMainWindow = openMainWindow
            menuBarController.openSettings = openSettings
        } else {
            menuBarController = MenuBarController(
                timerEngine: timerEngine,
                autoTrackingService: autoTrackingService,
                themeManager: themeManager,
                modelContainer: modelContainer,
                openMainWindow: openMainWindow,
                openSettings: openSettings
            )
        }

        if spotlightController == nil {
            let spotlight = QuickAddSpotlightController(
                timerEngine: timerEngine,
                themeManager: themeManager,
                modelContainer: modelContainer
            )
            spotlightController = spotlight
            HotKeyService.shared.onToggleSpotlightQuickAdd = { [weak spotlight] in
                spotlight?.toggle()
            }
            HotKeyService.shared.registerIfEnabled()
        }
    }

    func showDockIconIfNeeded() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func refreshDockVisibility() {
        let hasVisibleWindow = NSApp.windows.contains { window in
            window.isVisible && Self.isStandardAppWindow(window)
        }
        let desiredPolicy: NSApplication.ActivationPolicy = hasVisibleWindow ? .regular : .accessory
        if NSApp.activationPolicy() != desiredPolicy {
            NSApp.setActivationPolicy(desiredPolicy)
        }
    }

    private static func isStandardAppWindow(_ window: NSWindow) -> Bool {
        guard window.level == .normal, window.canBecomeKey else { return false }
        let className = NSStringFromClass(type(of: window))
        return !className.contains("MenuBarExtra") && !className.contains("StatusBar")
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        let action = response.actionIdentifier
        guard let rawID = content.userInfo["taskID"] as? String,
              let taskID = UUID(uuidString: rawID) else {
            return
        }

        if content.categoryIdentifier == NotificationService.autoMatchCategoryIdentifier,
           (action == UNNotificationDefaultActionIdentifier || action == NotificationService.autoMatchStartActionIdentifier) {
            await MainActor.run {
                self.autoTrackingService?.startAutoMatchedTaskFromNotification(taskID: taskID)
            }
        } else if content.categoryIdentifier == NotificationService.timeBlockCategoryIdentifier {
            if action == UNNotificationDefaultActionIdentifier || action == NotificationService.timeBlockStartActionIdentifier {
                await MainActor.run {
                    self.autoTrackingService?.startAutoMatchedTaskFromNotification(taskID: taskID)
                }
            } else if action == NotificationService.timeBlockSnoozeActionIdentifier {
                let taskTitle = (content.userInfo["taskTitle"] as? String) ?? "Scheduled Task"
                await MainActor.run {
                    NotificationService.shared.snoozeTimeBlockReminder(taskID: taskID, taskTitle: taskTitle, minutes: 5)
                }
            }
        }
    }
}
