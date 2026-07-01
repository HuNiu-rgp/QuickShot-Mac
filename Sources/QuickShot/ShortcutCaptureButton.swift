import AppKit

final class ShortcutCaptureButton: NSButton {
    var shortcut: Shortcut {
        didSet { title = shortcut.displayText }
    }
    var onChange: ((Shortcut) -> Void)?

    init(shortcut: Shortcut) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        title = shortcut.displayText
        bezelStyle = .rounded
        target = self
        action = #selector(beginCapture)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    @objc private func beginCapture() {
        title = "请按快捷键"
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = Shortcut.carbonModifiers(from: event.modifierFlags)
        guard modifiers != 0 else {
            NSSound.beep()
            title = shortcut.displayText
            return
        }

        shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        onChange?(shortcut)
        window?.makeFirstResponder(nil)
    }
}
