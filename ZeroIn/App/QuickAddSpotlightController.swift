import AppKit
import SwiftData
import SwiftUI

private final class SpotlightPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickAddSpotlightController {
    private let panel: SpotlightPanel
    private let timerEngine: TimerEngine
    private let themeManager: ThemeManager
    private let modelContainer: ModelContainer
    private var resignKeyObserver: NSObjectProtocol?

    init(
        timerEngine: TimerEngine,
        themeManager: ThemeManager,
        modelContainer: ModelContainer
    ) {
        self.timerEngine = timerEngine
        self.themeManager = themeManager
        self.modelContainer = modelContainer

        self.panel = SpotlightPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 140),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel()
    }

    private func configurePanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        }
    }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let rootView = QuickAddSpotlightView { [weak self] in
            self?.hide()
        }
        .environment(timerEngine)
        .environment(themeManager)
        .modelContainer(modelContainer)

        let hosting = NSHostingController(rootView: rootView)
        panel.contentViewController = hosting
        let fittingSize = hosting.view.fittingSize
        let width = max(648, fittingSize.width)
        let height = max(138, fittingSize.height)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            let x = frame.midX - width / 2
            let y = frame.maxY - frame.height * 0.28 - height + 24
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel.orderOut(nil)
    }
}
