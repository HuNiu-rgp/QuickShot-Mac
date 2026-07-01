import AppKit
import Darwin
import UniformTypeIdentifiers

final class AnnotationWindowController: NSWindowController {
    private var fileURL: URL
    private var canvas: AnnotationCanvasView
    private let colorWell = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 28))
    private let widthSlider = NSSlider(value: 4, minValue: 1, maxValue: 14, target: nil, action: nil)
    private let fontSizeSlider = NSSlider(value: 28, minValue: 12, maxValue: 96, target: nil, action: nil)
    private let fontSizeLabel = NSTextField(labelWithString: "字 28")
    private var toolButtons: [AnnotationTool: NSButton] = [:]
    private var keyDownMonitor: Any?
    private var shouldDeleteSourceOnClose = true
    private var didReleaseCanvasResources = false

    init?(fileURL: URL) {
        guard let image = NSImage(contentsOf: fileURL) else { return nil }
        self.fileURL = fileURL
        self.canvas = AnnotationCanvasView(image: image)

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 860)
        let windowWidth = min(max(760, image.size.width + 96), screenFrame.width - 80)
        let windowHeight = min(max(520, image.size.height + 150), screenFrame.height - 80)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "截图标注"
        window.minSize = NSSize(width: 760, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        connectCanvasCallbacks()
        buildContent()
        installKeyboardShortcuts()
        window.center()
    }

    deinit {
        if let keyDownMonitor {
            NSEvent.removeMonitor(keyDownMonitor)
        }
        releaseCanvasResources()
        NotificationCenter.default.removeObserver(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }
        contentView.subviews.forEach { $0.removeFromSuperview() }
        toolButtons.removeAll(keepingCapacity: false)
        didReleaseCanvasResources = false

        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 0
        root.translatesAutoresizingMaskIntoConstraints = false

        let toolbar = buildToolbar()
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.windowBackgroundColor
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas

        root.addArrangedSubview(toolbar)
        root.addArrangedSubview(scrollView)
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    func load(fileURL: URL) -> Bool {
        guard let image = NSImage(contentsOf: fileURL) else { return false }
        if shouldDeleteSourceOnClose {
            try? FileManager.default.removeItem(at: self.fileURL)
        }

        releaseCanvasResources()
        self.fileURL = fileURL
        self.canvas = AnnotationCanvasView(image: image)
        self.shouldDeleteSourceOnClose = true
        self.window?.title = "截图标注"
        connectCanvasCallbacks()
        resizeWindow(for: image)
        buildContent()
        return true
    }

    private func connectCanvasCallbacks() {
        canvas.onTextSelectionChanged = { [weak self] style in
            self?.syncTextControls(style: style)
        }
    }

    private func resizeWindow(for image: NSImage) {
        guard let window else { return }
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 860)
        let windowWidth = min(max(760, image.size.width + 96), screenFrame.width - 80)
        let windowHeight = min(max(520, image.size.height + 150), screenFrame.height - 80)
        window.setContentSize(NSSize(width: windowWidth, height: windowHeight))
        window.center()
    }

    private func buildToolbar() -> NSView {
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        bar.setHuggingPriority(.defaultLow, for: .horizontal)

        for tool in AnnotationTool.allCases {
            let button = toolButton(for: tool)
            toolButtons[tool] = button
            bar.addArrangedSubview(button)
        }

        bar.addArrangedSubview(separator())
        colorWell.color = .systemRed
        colorWell.target = self
        colorWell.action = #selector(styleChanged)
        bar.addArrangedSubview(colorWell)

        widthSlider.target = self
        widthSlider.action = #selector(styleChanged)
        widthSlider.toolTip = "线宽"
        widthSlider.widthAnchor.constraint(equalToConstant: 82).isActive = true
        bar.addArrangedSubview(widthSlider)

        fontSizeLabel.font = .systemFont(ofSize: 12)
        fontSizeLabel.textColor = .secondaryLabelColor
        fontSizeLabel.alignment = .right
        fontSizeLabel.toolTip = "字号"
        fontSizeLabel.widthAnchor.constraint(equalToConstant: 34).isActive = true
        bar.addArrangedSubview(fontSizeLabel)

        fontSizeSlider.target = self
        fontSizeSlider.action = #selector(fontSizeChanged)
        fontSizeSlider.toolTip = "字号"
        fontSizeSlider.widthAnchor.constraint(equalToConstant: 76).isActive = true
        bar.addArrangedSubview(fontSizeSlider)

        bar.addArrangedSubview(separator())
        bar.addArrangedSubview(iconButton(title: "缩小", symbol: "minus.magnifyingglass", action: #selector(zoomOut)))
        bar.addArrangedSubview(iconButton(title: "100%", symbol: "1.magnifyingglass", action: #selector(resetZoom)))
        bar.addArrangedSubview(iconButton(title: "放大", symbol: "plus.magnifyingglass", action: #selector(zoomIn)))

        bar.addArrangedSubview(separator())
        bar.addArrangedSubview(actionButton(title: "撤销", symbol: "arrow.uturn.backward", action: #selector(undo)))
        bar.addArrangedSubview(actionButton(title: "完成", symbol: "checkmark.circle", action: #selector(finishToClipboard)))
        bar.addArrangedSubview(actionButton(title: "保存", symbol: "square.and.arrow.down", action: #selector(save)))
        bar.addArrangedSubview(actionButton(title: "另存为", symbol: "folder", action: #selector(saveAs)))

        select(tool: .rectangle)
        return bar
    }

    private func toolButton(for tool: AnnotationTool) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title) ?? NSImage(), target: self, action: #selector(selectTool(_:)))
        button.image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title)
        button.bezelStyle = .texturedRounded
        button.setButtonType(.toggle)
        button.identifier = NSUserInterfaceItemIdentifier(tool.title)
        button.toolTip = tool.title
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return button
    }

    private func actionButton(title: String, symbol: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.bezelStyle = .rounded
        return button
    }

    private func iconButton(title: String, symbol: String, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(), target: self, action: action)
        button.bezelStyle = .texturedRounded
        button.toolTip = title
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return button
    }

    private func separator() -> NSView {
        let view = NSBox()
        view.boxType = .separator
        view.widthAnchor.constraint(equalToConstant: 1).isActive = true
        return view
    }

    @objc private func selectTool(_ sender: NSButton) {
        guard let tool = AnnotationTool.allCases.first(where: { $0.title == sender.identifier?.rawValue }) else { return }
        select(tool: tool)
    }

    private func select(tool: AnnotationTool) {
        canvas.tool = tool
        for (candidate, button) in toolButtons {
            button.state = candidate == tool ? .on : .off
        }
    }

    @objc private func styleChanged() {
        canvas.style.color = colorWell.color
        canvas.style.lineWidth = CGFloat(widthSlider.doubleValue)
    }

    @objc private func fontSizeChanged() {
        let fontSize = CGFloat(fontSizeSlider.doubleValue.rounded())
        canvas.style.fontSize = fontSize
        canvas.updateSelectedTextFontSize(fontSize)
        fontSizeLabel.stringValue = "字 \(Int(fontSize))"
    }

    @objc private func undo() {
        canvas.undo()
    }

    @objc private func zoomIn() {
        canvas.zoomIn()
    }

    @objc private func zoomOut() {
        canvas.zoomOut()
    }

    @objc private func resetZoom() {
        canvas.resetZoom()
    }

    @objc private func finishToClipboard() {
        guard let png = canvas.renderedPNGData() else {
            NSSound.beep()
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setData(png, forType: .png) {
            shouldDeleteSourceOnClose = false
            try? FileManager.default.removeItem(at: fileURL)
            window?.close()
        } else {
            NSSound.beep()
        }
    }

    @objc private func save() {
        shouldDeleteSourceOnClose = false
        write(to: fileURL)
    }

    @objc private func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = fileURL.lastPathComponent
        panel.directoryURL = fileURL.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            shouldDeleteSourceOnClose = false
            write(to: url)
        }
    }

    private func write(to url: URL) {
        guard let png = canvas.renderedPNGData() else {
            NSSound.beep()
            return
        }

        do {
            try png.write(to: url)
            window?.title = "截图标注 - 已保存"
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    private func installKeyboardShortcuts() {
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
                self.undo()
                return nil
            }
            if flags == .command, ["+", "="].contains(event.charactersIgnoringModifiers) {
                self.zoomIn()
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "-" {
                self.zoomOut()
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "0" {
                self.resetZoom()
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
                self.window?.close()
                return nil
            }
            if flags.isEmpty, event.keyCode == 53 {
                self.window?.close()
                return nil
            }
            return event
        }
    }

    func handleWindowWillClose() {
        if shouldDeleteSourceOnClose {
            try? FileManager.default.removeItem(at: fileURL)
        }
        releaseCanvasResources()
    }

    private func releaseCanvasResources() {
        guard !didReleaseCanvasResources else { return }
        didReleaseCanvasResources = true

        canvas.releaseLargeResources()
        canvas.removeFromSuperview()
        window?.contentView?.subviews.forEach { $0.removeFromSuperview() }
        malloc_zone_pressure_relief(nil, 0)
    }

    private func syncTextControls(style: AnnotationStyle?) {
        guard let style else { return }
        fontSizeSlider.doubleValue = Double(style.fontSize)
        fontSizeLabel.stringValue = "字 \(Int(style.fontSize))"
        colorWell.color = style.color
        canvas.style.color = style.color
        canvas.style.fontSize = style.fontSize
    }
}
