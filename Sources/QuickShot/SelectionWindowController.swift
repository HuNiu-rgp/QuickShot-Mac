import AppKit

final class SelectionWindowController: NSWindowController {
    struct Selection {
        let screen: NSScreen
        let rect: CGRect
    }

    private let onComplete: (Selection?) -> Void
    private var didComplete = false

    init(screen: NSScreen, onComplete: @escaping (Selection?) -> Void) {
        self.onComplete = onComplete
        let window = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.isReleasedWhenClosed = true
        super.init(window: window)

        window.contentView = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size)) { [weak self, weak window] rect in
            guard let self, !self.didComplete else { return }
            self.didComplete = true

            let selection = rect.map { Selection(screen: screen, rect: $0) }
            window?.orderOut(nil)
            window?.contentView = nil
            window?.close()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                onComplete(selection)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        window?.makeKeyAndOrderFront(nil)
    }

    deinit {
        window?.contentView = nil
        window?.close()
    }
}

final class SelectionView: NSView {
    private let onComplete: (CGRect?) -> Void
    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    init(frame frameRect: NSRect, onComplete: @escaping (CGRect?) -> Void) {
        self.onComplete = onComplete
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        window?.makeFirstResponder(self)
        NSCursor.crosshair.set()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        guard let rect = selectionRect else { return }
        NSColor.clear.setFill()
        rect.fill(using: .clear)

        NSColor.systemBlue.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        onComplete(selectionRect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onComplete(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    private var selectionRect: CGRect? {
        guard let startPoint, let currentPoint else { return nil }
        return CGRect(
            x: min(startPoint.x, currentPoint.x),
            y: min(startPoint.y, currentPoint.y),
            width: abs(startPoint.x - currentPoint.x),
            height: abs(startPoint.y - currentPoint.y)
        )
    }

}
