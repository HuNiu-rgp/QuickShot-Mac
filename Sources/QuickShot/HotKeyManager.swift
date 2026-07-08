import Carbon.HIToolbox
import Foundation

enum HotKeyAction {
    case fullScreen
    case selection
    case fullScreenRecording
    case selectionRecording
    case stopRecording
}

final class HotKeyManager {
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private let onAction: (HotKeyAction) -> Void

    private static let signature = OSType(
        UInt32(Character("Q").asciiValue!) << 24 |
        UInt32(Character("S").asciiValue!) << 16 |
        UInt32(Character("H").asciiValue!) << 8 |
        UInt32(Character("T").asciiValue!)
    )

    init(onAction: @escaping (HotKeyAction) -> Void) {
        self.onAction = onAction
        installHandler()
    }

    func register(shortcuts: [HotKeyAction: Shortcut]) {
        unregisterAll()
        if let shortcut = shortcuts[.fullScreen] {
            register(id: 1, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
        if let shortcut = shortcuts[.selection] {
            register(id: 2, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
        if let shortcut = shortcuts[.fullScreenRecording] {
            register(id: 3, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
        if let shortcut = shortcuts[.selectionRecording] {
            register(id: 4, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
        if let shortcut = shortcuts[.stopRecording] {
            register(id: 5, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
    }

    func unregisterAll() {
        for hotKeyRef in hotKeyRefs {
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
            }
        }
        hotKeyRefs.removeAll()
    }

    private func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if status == noErr {
            hotKeyRefs.append(hotKeyRef)
        } else {
            NSLog("QuickShot failed to register hot key \(id): \(status)")
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }

                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                manager.dispatch(id: hotKeyID.id)
                return noErr
            },
            1,
            &eventType,
            selfPointer,
            nil
        )
    }

    private func dispatch(id: UInt32) {
        switch id {
        case 1:
            onAction(.fullScreen)
        case 2:
            onAction(.selection)
        case 3:
            onAction(.fullScreenRecording)
        case 4:
            onAction(.selectionRecording)
        case 5:
            onAction(.stopRecording)
        default:
            break
        }
    }
}
