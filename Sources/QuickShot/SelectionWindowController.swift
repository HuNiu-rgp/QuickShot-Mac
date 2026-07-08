import AppKit

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionWindowController: NSWindowController {
    struct Selection {
        let screen: NSScreen
        let rect: CGRect
        let annotations: [AnnotationItem]
        let shouldSave: Bool
    }

    private let onComplete: (Selection?) -> Void
    private var didComplete = false

    init(screen: NSScreen, onComplete: @escaping (Selection?) -> Void) {
        self.onComplete = onComplete
        let previewBitmap = Self.screenBitmap(for: screen)
        let window = SelectionPanel(
            contentRect: screen.frame,
            styleMask: [.borderless],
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

        window.contentView = SelectionView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            previewBitmap: previewBitmap
        ) { [weak self, weak window] result in
            guard let self, !self.didComplete else { return }
            self.didComplete = true

            let selection = result.map {
                Selection(screen: screen, rect: $0.rect, annotations: $0.annotations, shouldSave: $0.shouldSave)
            }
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

    private static func screenBitmap(for screen: NSScreen) -> NSBitmapImageRep? {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShot-preview-\(UUID().uuidString).png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-R", screenCaptureRectArgument(screen.frame), fileURL.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }
        guard process.terminationStatus == 0,
              let image = NSImage(contentsOf: fileURL),
              let tiff = image.tiffRepresentation else {
            return nil
        }
        return NSBitmapImageRep(data: tiff)
    }

    private static func screenCaptureRectArgument(_ rect: CGRect) -> String {
        let integral = rect.integral
        return "\(Int(integral.minX)),\(Int(integral.minY)),\(Int(integral.width)),\(Int(integral.height))"
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(window?.contentView)
    }

    deinit {
        window?.contentView = nil
        window?.close()
    }
}

final class SelectionView: NSView, NSTextFieldDelegate {
    struct Result {
        let rect: CGRect
        let annotations: [AnnotationItem]
        let shouldSave: Bool
    }

    private struct ToolbarLayout {
        let frame: CGRect
        let toolButtons: [(AnnotationTool, CGRect)]
        let undoButton: CGRect
        let colorButtons: [(NSColor, CGRect)]
        let sizeButtons: [(CGFloat, CGRect)]
        let saveButton: CGRect
        let cancelButton: CGRect
        let confirmButton: CGRect
    }

    private enum ResizeHandle {
        case topLeft
        case top
        case topRight
        case left
        case right
        case bottomLeft
        case bottom
        case bottomRight
    }

    private let onComplete: (Result?) -> Void
    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var lockedRect: CGRect?
    private var isDraggingSelection = false
    private var isDrawingAnnotation = false
    private var activeResizeHandle: ResizeHandle?
    private var selectedTool: AnnotationTool = .rectangle
    private var annotationStartPoint: CGPoint?
    private var annotationCurrentPoint: CGPoint?
    private var currentPenPoints: [CGPoint] = []
    private var annotations: [AnnotationItem] = []
    private var selectedTextIndex: Int?
    private var draggedTextIndex: Int?
    private var resizedTextIndex: Int?
    private var textDragOffset = CGPoint.zero
    private weak var activeTextField: NSTextField?
    private var activeTextPoint: CGPoint?
    private var isCommittingText = false
    private let previewBitmap: NSBitmapImageRep?
    private var style = AnnotationStyle(color: .systemRed, lineWidth: 4, fontSize: 28)
    private let toolbarTools: [(AnnotationTool, String)] = [
        (.rectangle, "□"),
        (.ellipse, "○"),
        (.arrow, "↗"),
        (.pen, "╱"),
        (.mosaic, "▦"),
        (.text, "T")
    ]
    private let toolbarColors: [NSColor] = [
        .systemRed,
        .systemYellow,
        .systemBlue,
        .systemGreen,
        .black,
        .white
    ]
    private let brushSizes: [CGFloat] = [6, 14, 24]

    init(frame frameRect: NSRect, previewBitmap: NSBitmapImageRep?, onComplete: @escaping (Result?) -> Void) {
        self.previewBitmap = previewBitmap
        self.onComplete = onComplete
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func viewDidMoveToWindow() {
        window?.makeFirstResponder(self)
        NSCursor.crosshair.set()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let rect = activeSelectionRect else {
            NSColor.black.withAlphaComponent(0.35).setFill()
            bounds.fill()
            return
        }
        drawDimmedBackground(excluding: rect)

        NSColor.black.withAlphaComponent(0.01).setFill()
        rect.fill()

        drawSelectionFrame(rect)
        drawSizeLabel(for: rect)
        drawAnnotations()
        drawSelectedTextFrame()
        drawAnnotationPreview()
        if lockedRect != nil {
            drawToolbar(for: rect)
            drawToolHint(for: rect)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if let lockedRect {
            let layout = toolbarLayout(for: lockedRect)
            if layout.confirmButton.insetBy(dx: -6, dy: -6).contains(point) {
                commitActiveTextField()
                onComplete(Result(rect: lockedRect, annotations: annotations, shouldSave: false))
                return
            }
            if layout.cancelButton.insetBy(dx: -6, dy: -6).contains(point) {
                onComplete(nil)
                return
            }
            if layout.saveButton.insetBy(dx: -6, dy: -6).contains(point) {
                commitActiveTextField()
                onComplete(Result(rect: lockedRect, annotations: annotations, shouldSave: true))
                return
            }
            if layout.undoButton.insetBy(dx: -6, dy: -6).contains(point) {
                undoLastAnnotation()
                return
            }
            if let tool = layout.toolButtons.first(where: { $0.1.insetBy(dx: -5, dy: -5).contains(point) })?.0 {
                selectedTool = tool
                needsDisplay = true
                return
            }
            if let color = layout.colorButtons.first(where: { $0.1.insetBy(dx: -5, dy: -8).contains(point) })?.0 {
                style.color = color
                needsDisplay = true
                return
            }
            if let size = layout.sizeButtons.first(where: { $0.1.insetBy(dx: -8, dy: -8).contains(point) })?.0 {
                style.lineWidth = size
                needsDisplay = true
                return
            }
            commitActiveTextField()
            if let selectedTextIndex,
               textResizeHandleRect(for: selectedTextIndex).insetBy(dx: -6, dy: -6).contains(point) {
                resizedTextIndex = selectedTextIndex
                needsDisplay = true
                return
            }
            if let hit = textItem(at: point) {
                selectedTextIndex = hit.index
                draggedTextIndex = hit.index
                textDragOffset = CGPoint(x: point.x - hit.origin.x, y: point.y - hit.origin.y)
                needsDisplay = true
                return
            }
            if let handle = resizeHandle(at: point, in: lockedRect) {
                selectedTextIndex = nil
                activeResizeHandle = handle
                isDraggingSelection = true
                needsDisplay = true
                return
            }

            let boundedPoint = boundedToSelection(point)
            if selectedTool == .text {
                beginInlineText(at: boundedPoint)
                needsDisplay = true
                return
            }
            selectedTextIndex = nil
            annotationStartPoint = boundedPoint
            annotationCurrentPoint = boundedPoint
            currentPenPoints = [boundedPoint]
            isDrawingAnnotation = true
            needsDisplay = true
            return
        }

        annotations.removeAll()
        lockedRect = nil
        startPoint = point
        currentPoint = point
        isDraggingSelection = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if let index = resizedTextIndex {
            resizeTextItem(at: index, toward: boundedToSelection(convert(event.locationInWindow, from: nil)))
            needsDisplay = true
            return
        }
        if let index = draggedTextIndex {
            let point = boundedToSelection(convert(event.locationInWindow, from: nil))
            moveTextItem(at: index, to: CGPoint(x: point.x - textDragOffset.x, y: point.y - textDragOffset.y))
            needsDisplay = true
            return
        }
        if let handle = activeResizeHandle, let lockedRect {
            self.lockedRect = resizedRect(from: lockedRect, handle: handle, to: convert(event.locationInWindow, from: nil))
            needsDisplay = true
            return
        }
        if isDrawingAnnotation {
            let point = boundedToSelection(convert(event.locationInWindow, from: nil))
            annotationCurrentPoint = point
            if selectedTool == .pen || selectedTool == .mosaic {
                currentPenPoints.append(point)
            }
            needsDisplay = true
            return
        }
        guard isDraggingSelection else { return }
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if resizedTextIndex != nil || draggedTextIndex != nil {
            resizedTextIndex = nil
            draggedTextIndex = nil
            textDragOffset = .zero
            needsDisplay = true
            return
        }
        if activeResizeHandle != nil {
            activeResizeHandle = nil
            isDraggingSelection = false
            needsDisplay = true
            return
        }
        if isDrawingAnnotation {
            annotationCurrentPoint = boundedToSelection(convert(event.locationInWindow, from: nil))
            commitAnnotation()
            isDrawingAnnotation = false
            needsDisplay = true
            return
        }

        guard isDraggingSelection else { return }
        currentPoint = convert(event.locationInWindow, from: nil)
        isDraggingSelection = false

        guard let rect = selectionRect, rect.width > 2, rect.height > 2 else {
            lockedRect = nil
            needsDisplay = true
            return
        }
        lockedRect = rect
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoLastAnnotation()
            return
        }
        if event.keyCode == 53 {
            if activeTextField != nil {
                cancelActiveTextField()
                return
            }
            onComplete(nil)
            return
        }
        if event.keyCode == 36 {
            commitActiveTextField()
            guard let lockedRect else {
                onComplete(nil)
                return
            }
            onComplete(Result(rect: lockedRect, annotations: annotations, shouldSave: false))
            return
        }
        super.keyDown(with: event)
    }

    private var activeSelectionRect: CGRect? {
        lockedRect ?? selectionRect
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

    private func drawDimmedBackground(excluding rect: CGRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, rect.minY - bounds.minY)).fill()
        CGRect(x: bounds.minX, y: rect.maxY, width: bounds.width, height: max(0, bounds.maxY - rect.maxY)).fill()
        CGRect(x: bounds.minX, y: rect.minY, width: max(0, rect.minX - bounds.minX), height: rect.height).fill()
        CGRect(x: rect.maxX, y: rect.minY, width: max(0, bounds.maxX - rect.maxX), height: rect.height).fill()
    }

    private func drawSelectionFrame(_ rect: CGRect) {
        let green = NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.13, alpha: 1)
        green.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        path.stroke()

        green.setFill()
        for handle in handleRects(for: rect) {
            handle.fill()
        }
    }

    private func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width)) x \(Int(rect.height))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let labelRect = CGRect(
            x: rect.minX + 4,
            y: max(4, rect.minY - size.height - 6),
            width: size.width + 8,
            height: size.height + 4
        )
        NSColor.black.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 3, yRadius: 3).fill()
        text.draw(at: CGPoint(x: labelRect.minX + 4, y: labelRect.minY + 2), withAttributes: attributes)
    }

    private func drawToolbar(for rect: CGRect) {
        let layout = toolbarLayout(for: rect)
        let toolbar = layout.frame
        NSColor.white.setFill()
        NSBezierPath(roundedRect: toolbar, xRadius: 2, yRadius: 2).fill()
        NSColor.black.withAlphaComponent(0.10).setStroke()
        NSBezierPath(rect: toolbar).stroke()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.black.withAlphaComponent(0.76)
        ]
        for (tool, buttonRect) in layout.toolButtons {
            if tool == selectedTool {
                NSColor.systemBlue.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: buttonRect, xRadius: 4, yRadius: 4).fill()
            }
            let symbol = toolbarTools.first(where: { $0.0 == tool })?.1 ?? "?"
            draw(symbol, centeredIn: buttonRect, attributes: attributes)
        }

        drawSeparator(at: layout.undoButton.minX - 6, in: toolbar)
        draw("↶", centeredIn: layout.undoButton, attributes: attributes)

        drawSeparator(at: layout.colorButtons.first?.1.minX ?? toolbar.minX, in: toolbar)
        for (color, colorRect) in layout.colorButtons {
            color.setFill()
            NSBezierPath(rect: colorRect).fill()
            if sameColor(color, style.color) {
                NSColor.systemBlue.setStroke()
                let border = NSBezierPath(rect: colorRect.insetBy(dx: -3, dy: -3))
                border.lineWidth = 2
                border.stroke()
            } else {
                NSColor.black.withAlphaComponent(0.15).setStroke()
                NSBezierPath(rect: colorRect).stroke()
            }
        }

        if !layout.sizeButtons.isEmpty {
            drawSizePalette(layout.sizeButtons)
        }

        drawSeparator(at: layout.saveButton.minX - 6, in: toolbar)
        drawSymbol("square.and.arrow.down", centeredIn: layout.saveButton, fallback: "↓")

        drawSeparator(at: layout.cancelButton.minX - 6, in: toolbar)
        draw("×", centeredIn: layout.cancelButton, attributes: [.font: NSFont.systemFont(ofSize: 26, weight: .light), .foregroundColor: NSColor.systemRed])
        draw("✓", centeredIn: layout.confirmButton, attributes: [.font: NSFont.systemFont(ofSize: 25, weight: .regular), .foregroundColor: NSColor.systemGreen])
    }

    private func drawToolHint(for rect: CGRect) {
        let text = "当前：\(selectedTool.title)"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let toolbar = toolbarLayout(for: rect).frame
        let hintRect = CGRect(
            x: min(toolbar.maxX - size.width - 10, bounds.maxX - size.width - 12),
            y: toolbar.maxY + 6 <= bounds.maxY - size.height - 8 ? toolbar.maxY + 6 : max(8, toolbar.minY - size.height - 8),
            width: size.width + 10,
            height: size.height + 6
        )
        NSColor.black.withAlphaComponent(0.48).setFill()
        NSBezierPath(roundedRect: hintRect, xRadius: 3, yRadius: 3).fill()
        text.draw(at: CGPoint(x: hintRect.minX + 5, y: hintRect.minY + 3), withAttributes: attributes)
    }

    private func toolbarLayout(for rect: CGRect) -> ToolbarLayout {
        let buttonSize: CGFloat = 30
        let buttonGap: CGFloat = 2
        let colorSize: CGFloat = 14
        let colorGap: CGFloat = 5
        let separatorGap: CGFloat = 8
        let padding: CGFloat = 8
        let height: CGFloat = 42
        let toolsWidth = CGFloat(toolbarTools.count) * buttonSize + CGFloat(toolbarTools.count - 1) * buttonGap
        let colorsWidth = CGFloat(toolbarColors.count) * colorSize + CGFloat(toolbarColors.count - 1) * colorGap
        let width = padding * 2 + toolsWidth + separatorGap + buttonSize + separatorGap + colorsWidth + separatorGap + buttonSize * 3 + buttonGap * 2
        let preferredY = rect.maxY + 8
        let y = preferredY + height <= bounds.maxY - 8 ? preferredY : max(8, rect.minY - height - 8)
        let x = min(max(rect.minX, bounds.minX + 8), bounds.maxX - width - 8)
        let frame = CGRect(x: x, y: y, width: width, height: height)

        var cursor = frame.minX + padding
        var toolButtons: [(AnnotationTool, CGRect)] = []
        for (index, tool) in toolbarTools.map(\.0).enumerated() {
            let buttonRect = CGRect(x: cursor, y: frame.minY + 6, width: buttonSize, height: buttonSize)
            toolButtons.append((tool, buttonRect))
            cursor += buttonSize + (index == toolbarTools.count - 1 ? 0 : buttonGap)
        }

        cursor += separatorGap
        let undoButton = CGRect(x: cursor, y: frame.minY + 6, width: buttonSize, height: buttonSize)
        cursor += buttonSize + separatorGap

        var colorButtons: [(NSColor, CGRect)] = []
        for (index, color) in toolbarColors.enumerated() {
            let colorRect = CGRect(x: cursor, y: frame.midY - colorSize / 2, width: colorSize, height: colorSize)
            colorButtons.append((color, colorRect))
            cursor += colorSize + (index == toolbarColors.count - 1 ? 0 : colorGap)
        }

        cursor += separatorGap
        let saveButton = CGRect(x: cursor, y: frame.minY + 6, width: buttonSize, height: buttonSize)
        cursor += buttonSize + buttonGap
        let cancelButton = CGRect(x: cursor, y: frame.minY + 6, width: buttonSize, height: buttonSize)
        cursor += buttonSize + buttonGap
        let confirmButton = CGRect(x: cursor, y: frame.minY + 6, width: buttonSize, height: buttonSize)

        return ToolbarLayout(
            frame: frame,
            toolButtons: toolButtons,
            undoButton: undoButton,
            colorButtons: colorButtons,
            sizeButtons: brushSizeButtons(near: frame),
            saveButton: saveButton,
            cancelButton: cancelButton,
            confirmButton: confirmButton
        )
    }

    private func brushSizeButtons(near toolbar: CGRect) -> [(CGFloat, CGRect)] {
        guard selectedTool == .pen || selectedTool == .mosaic else { return [] }
        let width: CGFloat = 126
        let height: CGFloat = 44
        let y = toolbar.maxY + 8 <= bounds.maxY - height ? toolbar.maxY + 8 : toolbar.minY - height - 8
        let x = min(max(toolbar.minX + 86, bounds.minX + 8), bounds.maxX - width - 8)
        let panel = CGRect(x: x, y: y, width: width, height: height)
        return brushSizes.enumerated().map { index, size in
            let centerX = panel.minX + 26 + CGFloat(index) * 36
            return (size, CGRect(x: centerX - 14, y: panel.midY - 14, width: 28, height: 28))
        }
    }

    private func drawSizePalette(_ buttons: [(CGFloat, CGRect)]) {
        guard let first = buttons.first?.1, let last = buttons.last?.1 else { return }
        let panel = first.union(last).insetBy(dx: -14, dy: -8)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: panel, xRadius: 2, yRadius: 2).fill()
        NSColor.black.withAlphaComponent(0.10).setStroke()
        NSBezierPath(rect: panel).stroke()

        for (size, rect) in buttons {
            let isSelected = abs(style.lineWidth - size) < 0.1
            let radius = min(max(size / 3, 3), 10)
            (isSelected ? NSColor.systemGreen : NSColor.black.withAlphaComponent(0.22)).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: radius * 2, height: radius * 2)).fill()
        }
    }

    private func draw(_ text: String, centeredIn rect: CGRect, attributes: [NSAttributedString.Key: Any]) {
        let size = text.size(withAttributes: attributes)
        let point = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        text.draw(at: point, withAttributes: attributes)
    }

    private func drawSymbol(_ name: String, centeredIn rect: CGRect, fallback: String) {
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
            image.isTemplate = true
            NSColor.black.withAlphaComponent(0.72).set()
            let size = CGSize(width: 18, height: 18)
            image.draw(
                in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
        } else {
            draw(
                fallback,
                centeredIn: rect,
                attributes: [.font: NSFont.systemFont(ofSize: 19, weight: .light), .foregroundColor: NSColor.black.withAlphaComponent(0.72)]
            )
        }
    }

    private func drawSeparator(at x: CGFloat, in rect: CGRect) {
        NSColor.black.withAlphaComponent(0.12).setStroke()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: x, y: rect.minY + 10))
        path.line(to: CGPoint(x: x, y: rect.maxY - 10))
        path.lineWidth = 1
        path.stroke()
    }

    private func sameColor(_ lhs: NSColor, _ rhs: NSColor) -> Bool {
        guard let left = lhs.usingColorSpace(.deviceRGB),
              let right = rhs.usingColorSpace(.deviceRGB) else {
            return lhs == rhs
        }
        return abs(left.redComponent - right.redComponent) < 0.01
            && abs(left.greenComponent - right.greenComponent) < 0.01
            && abs(left.blueComponent - right.blueComponent) < 0.01
            && abs(left.alphaComponent - right.alphaComponent) < 0.01
    }

    private func handleRects(for rect: CGRect) -> [CGRect] {
        let size: CGFloat = 7
        let half = size / 2
        let points = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        return points.map { CGRect(x: $0.x - half, y: $0.y - half, width: size, height: size) }
    }

    private func resizeHandle(at point: CGPoint, in rect: CGRect) -> ResizeHandle? {
        let hitSize: CGFloat = 18
        let half = hitSize / 2
        let handles: [(ResizeHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.top, CGPoint(x: rect.midX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.left, CGPoint(x: rect.minX, y: rect.midY)),
            (.right, CGPoint(x: rect.maxX, y: rect.midY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.bottom, CGPoint(x: rect.midX, y: rect.maxY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY))
        ]
        return handles.first { _, center in
            CGRect(x: center.x - half, y: center.y - half, width: hitSize, height: hitSize).contains(point)
        }?.0
    }

    private func resizedRect(from rect: CGRect, handle: ResizeHandle, to point: CGPoint) -> CGRect {
        var minX = rect.minX
        var minY = rect.minY
        var maxX = rect.maxX
        var maxY = rect.maxY
        let bounded = CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )

        switch handle {
        case .topLeft:
            minX = bounded.x
            minY = bounded.y
        case .top:
            minY = bounded.y
        case .topRight:
            maxX = bounded.x
            minY = bounded.y
        case .left:
            minX = bounded.x
        case .right:
            maxX = bounded.x
        case .bottomLeft:
            minX = bounded.x
            maxY = bounded.y
        case .bottom:
            maxY = bounded.y
        case .bottomRight:
            maxX = bounded.x
            maxY = bounded.y
        }

        let minSize: CGFloat = 12
        if maxX - minX < minSize {
            if handle == .left || handle == .topLeft || handle == .bottomLeft {
                minX = maxX - minSize
            } else {
                maxX = minX + minSize
            }
        }
        if maxY - minY < minSize {
            if handle == .top || handle == .topLeft || handle == .topRight {
                minY = maxY - minSize
            } else {
                maxY = minY + minSize
            }
        }

        return CGRect(
            x: min(max(minX, bounds.minX), bounds.maxX - minSize),
            y: min(max(minY, bounds.minY), bounds.maxY - minSize),
            width: min(maxX - minX, bounds.maxX - minX),
            height: min(maxY - minY, bounds.maxY - minY)
        ).integral
    }

    private func boundedToSelection(_ point: CGPoint) -> CGPoint {
        guard let lockedRect else { return point }
        return CGPoint(
            x: min(max(point.x, lockedRect.minX), lockedRect.maxX),
            y: min(max(point.y, lockedRect.minY), lockedRect.maxY)
        )
    }

    private func commitAnnotation() {
        guard let start = annotationStartPoint, let end = annotationCurrentPoint else {
            clearAnnotationPreview()
            return
        }
        switch selectedTool {
        case .rectangle:
            annotations.append(.rectangle(normalizedRect(from: start, to: end), style))
        case .ellipse:
            annotations.append(.ellipse(normalizedRect(from: start, to: end), style))
        case .arrow:
            annotations.append(.arrow(start, end, style))
        case .pen:
            annotations.append(.pen(currentPenPoints, style))
        case .mosaic:
            if currentPenPoints.count > 1 {
                annotations.append(.mosaic(currentPenPoints, style.lineWidth))
            }
        case .text:
            break
        }
        clearAnnotationPreview()
    }

    private func drawAnnotations() {
        for item in annotations {
            draw(item)
        }
    }

    private func drawSelectedTextFrame() {
        guard let selectedTextIndex,
              annotations.indices.contains(selectedTextIndex),
              case let .text(text, point, style) = annotations[selectedTextIndex] else {
            return
        }
        let rect = textRect(text, at: point, style: style).insetBy(dx: -4, dy: -4)
        NSColor.systemBlue.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1
        path.stroke()

        NSColor.systemBlue.setFill()
        textResizeHandleRect(for: selectedTextIndex).fill()
    }

    private func drawAnnotationPreview() {
        guard let start = annotationStartPoint, let end = annotationCurrentPoint, isDrawingAnnotation else { return }
        switch selectedTool {
        case .rectangle:
            draw(.rectangle(normalizedRect(from: start, to: end), style))
        case .ellipse:
            draw(.ellipse(normalizedRect(from: start, to: end), style))
        case .arrow:
            draw(.arrow(start, end, style))
        case .pen:
            draw(.pen(currentPenPoints, style))
        case .mosaic:
            draw(.mosaic(currentPenPoints, style.lineWidth))
        case .text:
            break
        }
    }

    private func draw(_ item: AnnotationItem) {
        switch item {
        case let .rectangle(rect, style):
            style.color.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = style.lineWidth
            path.stroke()
        case let .ellipse(rect, style):
            style.color.setStroke()
            let path = NSBezierPath(ovalIn: rect)
            path.lineWidth = style.lineWidth
            path.stroke()
        case let .arrow(start, end, style):
            drawArrow(from: start, to: end, style: style)
        case let .pen(points, style):
            guard points.count > 1 else { return }
            style.color.setStroke()
            let path = NSBezierPath()
            path.move(to: points[0])
            for point in points.dropFirst() {
                path.line(to: point)
            }
            path.lineWidth = style.lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        case let .text(text, point, style):
            drawText(text, at: point, style: style)
        case let .mosaic(points, size):
            drawMosaicPreview(points: points, brushSize: size)
        }
    }

    private func undoLastAnnotation() {
        if activeTextField != nil {
            cancelActiveTextField()
            return
        }
        guard !annotations.isEmpty else { return }
        _ = annotations.popLast()
        selectedTextIndex = nil
        needsDisplay = true
    }

    private func beginInlineText(at point: CGPoint) {
        commitActiveTextField()
        let field = NSTextField(frame: CGRect(x: point.x, y: point.y, width: 180, height: max(30, style.fontSize + 10)))
        field.delegate = self
        field.font = NSFont.boldSystemFont(ofSize: style.fontSize)
        field.textColor = style.color
        field.backgroundColor = NSColor.white.withAlphaComponent(0.18)
        field.drawsBackground = true
        field.isBordered = true
        field.focusRingType = .none
        field.placeholderString = "输入文字"
        field.target = self
        field.action = #selector(commitTextFieldAction(_:))
        addSubview(field)
        activeTextField = field
        activeTextPoint = point
        window?.makeFirstResponder(field)
    }

    @objc private func commitTextFieldAction(_ sender: NSTextField) {
        commitActiveTextField()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitActiveTextField()
    }

    private func commitActiveTextField() {
        guard !isCommittingText else { return }
        guard let field = activeTextField else { return }
        isCommittingText = true
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let point = activeTextPoint ?? field.frame.origin
        activeTextField = nil
        activeTextPoint = nil
        field.removeFromSuperview()
        if !text.isEmpty {
            selectedTextIndex = annotations.count
            annotations.append(.text(text, point, style))
            needsDisplay = true
        }
        window?.makeFirstResponder(self)
        isCommittingText = false
    }

    private func cancelActiveTextField() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        activeTextPoint = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func drawText(_ text: String, at point: CGPoint, style: AnnotationStyle) {
        text.draw(at: point, withAttributes: textAttributes(for: style))
    }

    private func textItem(at point: CGPoint) -> (index: Int, origin: CGPoint)? {
        for index in annotations.indices.reversed() {
            guard case let .text(text, origin, style) = annotations[index] else { continue }
            if textRect(text, at: origin, style: style).insetBy(dx: -8, dy: -8).contains(point) {
                return (index, origin)
            }
        }
        return nil
    }

    private func textResizeHandleRect(for index: Int) -> CGRect {
        guard annotations.indices.contains(index),
              case let .text(text, point, style) = annotations[index] else {
            return .zero
        }
        let rect = textRect(text, at: point, style: style)
        return CGRect(x: rect.maxX - 3, y: rect.maxY - 3, width: 8, height: 8)
    }

    private func moveTextItem(at index: Int, to point: CGPoint) {
        guard annotations.indices.contains(index),
              case let .text(text, _, style) = annotations[index],
              let lockedRect else {
            return
        }
        let size = text.size(withAttributes: textAttributes(for: style))
        let boundedOrigin = CGPoint(
            x: min(max(point.x, lockedRect.minX), max(lockedRect.minX, lockedRect.maxX - size.width)),
            y: min(max(point.y, lockedRect.minY), max(lockedRect.minY, lockedRect.maxY - size.height))
        )
        annotations[index] = .text(text, boundedOrigin, style)
    }

    private func resizeTextItem(at index: Int, toward point: CGPoint) {
        guard annotations.indices.contains(index),
              case let .text(text, origin, itemStyle) = annotations[index] else {
            return
        }
        let size = text.size(withAttributes: textAttributes(for: itemStyle))
        guard size.width > 0, size.height > 0 else { return }
        let scale = max(
            (point.x - origin.x) / max(size.width, 1),
            (point.y - origin.y) / max(size.height, 1),
            0.2
        )
        var updatedStyle = itemStyle
        updatedStyle.fontSize = min(max(itemStyle.fontSize * scale, 10), 120)
        annotations[index] = .text(text, origin, updatedStyle)
    }

    private func textRect(_ text: String, at point: CGPoint, style: AnnotationStyle) -> CGRect {
        CGRect(origin: point, size: text.size(withAttributes: textAttributes(for: style)))
    }

    private func drawMosaicPreview(points: [CGPoint], brushSize: CGFloat) {
        guard !points.isEmpty else { return }
        let block = max(8, brushSize)
        NSGraphicsContext.saveGraphicsState()
        for (index, point) in points.enumerated() where index.isMultiple(of: 2) {
            let origin = CGPoint(x: point.x - block / 2, y: point.y - block / 2)
            var y = origin.y
            while y < origin.y + block {
                var x = origin.x
                while x < origin.x + block {
                    previewColor(at: CGPoint(x: x + block / 4, y: y + block / 4)).setFill()
                    CGRect(x: x, y: y, width: block / 2, height: block / 2).fill()
                    x += block / 2
                }
                y += block / 2
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func previewColor(at point: CGPoint) -> NSColor {
        guard let bitmap = previewBitmap else {
            return NSColor(calibratedWhite: 0.78, alpha: 0.95)
        }
        let pixelX = Int(min(max(point.x / max(bounds.width, 1) * CGFloat(bitmap.pixelsWide), 0), CGFloat(bitmap.pixelsWide - 1)))
        let pixelY = Int(min(max(point.y / max(bounds.height, 1) * CGFloat(bitmap.pixelsHigh), 0), CGFloat(bitmap.pixelsHigh - 1)))
        return bitmap.colorAt(x: pixelX, y: pixelY)?.withAlphaComponent(0.98) ?? NSColor(calibratedWhite: 0.78, alpha: 0.95)
    }

    private func textAttributes(for style: AnnotationStyle) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.boldSystemFont(ofSize: style.fontSize),
            .foregroundColor: style.color
        ]
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, style: AnnotationStyle) {
        style.color.setStroke()
        style.color.setFill()
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineWidth = style.lineWidth
        path.lineCapStyle = .round
        path.stroke()

        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength: CGFloat = max(12, style.lineWidth * 4)
        let wing: CGFloat = .pi / 7
        let p1 = CGPoint(x: end.x - cos(angle - wing) * headLength, y: end.y - sin(angle - wing) * headLength)
        let p2 = CGPoint(x: end.x - cos(angle + wing) * headLength, y: end.y - sin(angle + wing) * headLength)
        let head = NSBezierPath()
        head.move(to: end)
        head.line(to: p1)
        head.line(to: p2)
        head.close()
        head.fill()
    }

    private func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(start.x - end.x),
            height: abs(start.y - end.y)
        )
    }

    private func clearAnnotationPreview() {
        annotationStartPoint = nil
        annotationCurrentPoint = nil
        currentPenPoints.removeAll(keepingCapacity: false)
    }
}
