import Carbon
import Foundation

@MainActor
final class HotKeyService {
    static let shared = HotKeyService()

    enum SettingsKey {
        static let enabled = "zeroin.hotkeys.enabled"
    }

    var onToggleMenuBarTray: (() -> Void)?
    var onToggleActiveTimer: (() -> Void)?
    var onToggleSpotlightQuickAdd: (() -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var toggleTrayHotKeyRef: EventHotKeyRef?
    private var toggleTimerHotKeyRef: EventHotKeyRef?
    private var spotlightHotKeyRef: EventHotKeyRef?

    private static let signature: OSType = 0x5A52494E // 'ZRIN'
    private static let trayHotKeyID: UInt32 = 1
    private static let timerHotKeyID: UInt32 = 2
    private static let spotlightHotKeyID: UInt32 = 3

    private init() {
        if UserDefaults.standard.object(forKey: SettingsKey.enabled) == nil {
            UserDefaults.standard.set(true, forKey: SettingsKey.enabled)
        }
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: SettingsKey.enabled) }
        set {
            UserDefaults.standard.set(newValue, forKey: SettingsKey.enabled)
            if newValue {
                register()
            } else {
                unregister()
            }
        }
    }

    func registerIfEnabled() {
        guard isEnabled else { return }
        register()
    }

    func register() {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }

                let service = Unmanaged<HotKeyService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    service.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else { return }

        let trayModifiers = UInt32(cmdKey | shiftKey | optionKey)
        let timerModifiers = UInt32(cmdKey | shiftKey)

        // ⌘⇧⌥Space (kVK_Space = 49)
        let trayID = EventHotKeyID(signature: Self.signature, id: Self.trayHotKeyID)
        RegisterEventHotKey(
            UInt32(kVK_Space),
            trayModifiers,
            trayID,
            GetApplicationEventTarget(),
            0,
            &toggleTrayHotKeyRef
        )

        // ⌘⇧P (kVK_ANSI_P = 35)
        let timerID = EventHotKeyID(signature: Self.signature, id: Self.timerHotKeyID)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_P),
            timerModifiers,
            timerID,
            GetApplicationEventTarget(),
            0,
            &toggleTimerHotKeyRef
        )

        // ⌘⇧K (kVK_ANSI_K = 40)
        let spotlightID = EventHotKeyID(signature: Self.signature, id: Self.spotlightHotKeyID)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_K),
            timerModifiers,
            spotlightID,
            GetApplicationEventTarget(),
            0,
            &spotlightHotKeyRef
        )
    }

    func unregister() {
        if let toggleTrayHotKeyRef {
            UnregisterEventHotKey(toggleTrayHotKeyRef)
            self.toggleTrayHotKeyRef = nil
        }
        if let toggleTimerHotKeyRef {
            UnregisterEventHotKey(toggleTimerHotKeyRef)
            self.toggleTimerHotKeyRef = nil
        }
        if let spotlightHotKeyRef {
            UnregisterEventHotKey(spotlightHotKeyRef)
            self.spotlightHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case Self.trayHotKeyID:
            onToggleMenuBarTray?()
        case Self.timerHotKeyID:
            onToggleActiveTimer?()
        case Self.spotlightHotKeyID:
            onToggleSpotlightQuickAdd?()
        default:
            break
        }
    }
}
