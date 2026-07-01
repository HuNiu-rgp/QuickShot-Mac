import AppKit

final class CenteredCanvasContainerView: NSView {
    let canvas: AnnotationCanvasView
    private let padding: CGFloat = 32

    init(canvas: AnnotationCanvasView) {
        self.canvas = canvas
        super.init(frame: NSRect(origin: .zero, size: canvas.frame.size))
        addSubview(canvas)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let x = max(padding, (bounds.width - canvas.frame.width) / 2)
        let y = max(padding, (bounds.height - canvas.frame.height) / 2)
        canvas.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func fit(to visibleSize: NSSize) {
        let width = max(canvas.frame.width + padding * 2, visibleSize.width)
        let height = max(canvas.frame.height + padding * 2, visibleSize.height)
        frame = NSRect(x: 0, y: 0, width: width, height: height)
        needsLayout = true
    }
}
