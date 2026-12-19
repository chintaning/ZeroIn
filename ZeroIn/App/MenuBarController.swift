import AppKit
import Observation
import SwiftData
import SwiftUI

private final class MenuBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let panel: MenuBarPanel
    private let hostingController: NSHostingController<AnyView>
    private let timerEngine: TimerEngine
    private let themeManager: ThemeManager
    private let modelContainer: ModelContainer

    private var globalClickMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    var openMainWindow: () -> Void
    var openSettings: () -> Void

    init(
        timerEngine: TimerEngine,
        themeManager: ThemeManager,
        modelContainer: ModelContainer,
        openMainWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) {
        self.timerEngine = timerEngine
        self.themeManager = themeManager
        self.modelContainer = modelContainer
        self.openMainWindow = openMainWindow
        self.openSettings = openSettings

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panel = MenuBarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        var closeHandler: (() -> Void)?
        var openWindowHandler: (() -> Void)?

        let rootView = AnyView(
            MenuBarPopoverView(openMainWindow: {
                closeHandler?()
                openWindowHandler?()
            })
            .environment(timerEngine)
            .environment(themeManager)
            .modelContainer(modelContainer)
        )
        self.hostingController = NSHostingController(rootView: rootView)

        super.init()

        closeHandler = { [weak self] in self?.closePopover() }
        openWindowHandler = { [weak self] in self?.openMainWindow() }

        configurePanel()
        configureStatusButton()
        observeTimerState()

        HotKeyService.shared.onToggleMenuBarTray = { [weak self] in
            self?.toggleFromHotKey()
        }
        HotKeyService.shared.onToggleActiveTimer = { [weak self] in
            self?.timerEngine.toggleActiveOrLastTask()
        }
        HotKeyService.shared.registerIfEnabled()
    }

    func toggleFromHotKey() {
        guard let button = statusItem.button else { return }
        togglePanel(relativeTo: button)
    }

    private func configurePanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.contentViewController = hostingController

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusButtonAppearance()
    }

    private func observeTimerState() {
        withObservationTracking {
            _ = timerEngine.menuBarLabelText
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateStatusButtonAppearance()
                self?.observeTimerState()
            }
        }
    }

    private func updateStatusButtonAppearance() {
        guard let button = statusItem.button else { return }

        if let labelText = timerEngine.menuBarLabelText {
            button.image = nil
            let font = NSFont.monospacedDigitSystemFont(
                ofSize: NSFont.systemFontSize(for: .regular),
                weight: .medium
            )
            button.attributedTitle = NSAttributedString(
                string: labelText,
                attributes: [.font: font]
            )
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            let image = NSImage(named: "MenuBarIcon")
                ?? NSImage(systemSymbolName: "scope", accessibilityDescription: "ZeroIn")
            image?.isTemplate = true
            image?.size = NSSize(width: 18, height: 18)
            button.image = image
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel(relativeTo: sender)
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            closePopover()
            showContextMenu(from: sender)
        } else {
            togglePanel(relativeTo: sender)
        }
    }

    private func togglePanel(relativeTo button: NSStatusBarButton) {
        if panel.isVisible {
            closePopover()
        } else {
            showPanel(relativeTo: button)
        }
    }

    private func showPanel(relativeTo button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }

        panel.appearance = themeManager.appearanceMode.nsAppearance
        let panelSize = NSSize(width: 360, height: 460)

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonScreenRect = buttonWindow.convertToScreen(buttonRectInWindow)

        var originX = buttonScreenRect.midX - panelSize.width / 2
        if let screenFrame = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame {
            originX = max(screenFrame.minX + 8, min(originX, screenFrame.maxX - panelSize.width - 8))
        }
        let originY = buttonScreenRect.minY - panelSize.height - 1

        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: panelSize), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        installOutsideClickMonitor()
    }

    func closePopover() {
        removeOutsideClickMonitor()
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()

        if let activeTask = timerEngine.activeTask {
            let titleItem = NSMenuItem(
                title: "Focusing: \(activeTask.title)",
                action: nil,
                keyEquivalent: ""
            )
            titleItem.isEnabled = false
            menu.addItem(titleItem)

            let pauseItem = NSMenuItem(
                title: "Pause Timer",
                action: #selector(pauseActiveTimer),
                keyEquivalent: ""
            )
            pauseItem.target = self
            menu.addItem(pauseItem)
            menu.addItem(.separator())
        }

        let openBoardItem = NSMenuItem(
            title: "Open Board",
            action: #selector(openBoardAction),
            keyEquivalent: ""
        )
        openBoardItem.target = self
        menu.addItem(openBoardItem)

        let settingsItem = NSMenuItem(
            title: "Settings...",
            action: #selector(openSettingsAction),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(
            title: "Check for Updates...",
            action: #selector(checkForUpdatesAction),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit ZeroIn",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func pauseActiveTimer() {
        timerEngine.pause()
    }

    @objc private func openBoardAction() {
        openMainWindow()
    }

    @objc private func openSettingsAction() {
        openSettings()
    }

    @objc private func checkForUpdatesAction() {
        openMainWindow()
        Task {
            await UpdateService.shared.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
