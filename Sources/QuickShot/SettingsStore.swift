import Foundation

final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard
    private let fullKey = "quickshot.fullScreenShortcut"
    private let selectionKey = "quickshot.selectionShortcut"

    var fullScreenShortcut: Shortcut {
        get { shortcut(for: fullKey, fallback: .defaultFullScreen) }
        set { save(newValue, for: fullKey) }
    }

    var selectionShortcut: Shortcut {
        get { shortcut(for: selectionKey, fallback: .defaultSelection) }
        set { save(newValue, for: selectionKey) }
    }

    private func shortcut(for key: String, fallback: Shortcut) -> Shortcut {
        guard let data = defaults.dictionary(forKey: key),
              let keyCode = data["keyCode"] as? NSNumber,
              let modifiers = data["modifiers"] as? NSNumber else {
            return fallback
        }
        return Shortcut(keyCode: keyCode.uint32Value, modifiers: modifiers.uint32Value)
    }

    private func save(_ shortcut: Shortcut, for key: String) {
        defaults.set(["keyCode": shortcut.keyCode, "modifiers": shortcut.modifiers], forKey: key)
    }
}
