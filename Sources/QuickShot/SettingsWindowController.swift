import AppKit

final class SettingsWindowController: NSWindowController {
    private let store = SettingsStore.shared
    var onShortcutsChanged: (() -> Void)?

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "快截设置"
        window.center()
        self.init(window: window)
        buildContent()
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "自定义快捷键")
        title.font = .boldSystemFont(ofSize: 18)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(row(label: "全屏截图", shortcut: store.fullScreenShortcut) { [weak self] shortcut in
            self?.store.fullScreenShortcut = shortcut
            self?.onShortcutsChanged?()
        })
        stack.addArrangedSubview(row(label: "区域截图", shortcut: store.selectionShortcut) { [weak self] shortcut in
            self?.store.selectionShortcut = shortcut
            self?.onShortcutsChanged?()
        })
        stack.addArrangedSubview(row(label: "全屏录屏", shortcut: store.fullScreenRecordingShortcut) { [weak self] shortcut in
            self?.store.fullScreenRecordingShortcut = shortcut
            self?.onShortcutsChanged?()
        })
        stack.addArrangedSubview(row(label: "区域录屏", shortcut: store.selectionRecordingShortcut) { [weak self] shortcut in
            self?.store.selectionRecordingShortcut = shortcut
            self?.onShortcutsChanged?()
        })
        stack.addArrangedSubview(row(label: "停止录屏", shortcut: store.stopRecordingShortcut) { [weak self] shortcut in
            self?.store.stopRecordingShortcut = shortcut
            self?.onShortcutsChanged?()
        })

        let hint = NSTextField(labelWithString: "点击快捷键按钮后，按下新的组合键。建议至少包含 ⌃ / ⌥ / ⌘ 中的一个。")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 2
        stack.addArrangedSubview(hint)

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24)
        ])
    }

    private func row(label: String, shortcut: Shortcut, onChange: @escaping (Shortcut) -> Void) -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 16

        let labelView = NSTextField(labelWithString: label)
        labelView.font = .systemFont(ofSize: 14)
        labelView.widthAnchor.constraint(equalToConstant: 110).isActive = true

        let button = ShortcutCaptureButton(shortcut: shortcut)
        button.onChange = onChange
        button.widthAnchor.constraint(equalToConstant: 180).isActive = true

        stack.addArrangedSubview(labelView)
        stack.addArrangedSubview(button)
        return stack
    }
}
