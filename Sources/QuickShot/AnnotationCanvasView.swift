import AppKit

final class AnnotationCanvasView: NSView {
    private var image: NSImage?
    private let imageSize: NSSize
    private let imageRect: CGRect
    private(set) var zoomScale: CGFloat = 1.0
    var tool: AnnotationTool = .rectangle
    var style = AnnotationStyle()
    var onTextSelectionChanged: ((AnnotationStyle?) -> Void)?
    var items: [AnnotationItem] = [] {
        didSet { needsDisplay = true }
    }

    private lazy var mosaicBitmap: NSBitmapImageRep? = makeMosaicBitmap()
    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var currentPenPoints: [CGPoint] = []
    private var selectedTextIndex: Int? {
        didSet { notifyTextSelection() }
    }
    private var draggedTextIndex: Int?
    private var draggedTextOffset = CGPoint.zero

    init(image: NSImage) {
        self.image = image
        self.imageSize = image.size
        self.imageRect = NSRect(origin: .zero, size: image.size)
        super.init(frame: NSRect(origin: .zero, size: image.size))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.scale(by: zoomScale)
        transform.concat()
        drawContent(in: imageRect)
        NSGraphicsContext.restoreGraphicsState()
    }

    func setZoomScale(_ scale: CGFloat) {
        zoomScale = min(max(scale, 0.25), 4.0)
        frame.size = NSSize(width: imageSize.width * zoomScale, height: imageSize.height * zoomScale)
        needsDisplay = true
        enclosingScrollView?.contentView.needsLayout = true
    }

    func zoomIn() {
        setZoomScale(zoomScale * 1.25)
    }

    func zoomOut() {
        setZoomScale(zoomScale / 1.25)
    }

    func resetZoom() {
        setZoomScale(1.0)
    }

    private func drawContent(in rect: CGRect) {
        image?.draw(in: rect)
        for item in items {
            draw(item)
        }
        drawPreview()
    }

    override func mouseDown(with event: NSEvent) {
        let point = imagePoint(from: event)
        if let hit = textItemIndex(at: point) {
            selectedTextIndex = hit.index
            draggedTextIndex = hit.index
            draggedTextOffset = CGPoint(x: point.x - hit.origin.x, y: point.y - hit.origin.y)
            NSCursor.closedHand.set()
            return
        }

        startPoint = bounded(point)
        currentPoint = startPoint
        currentPenPoints = [startPoint].compactMap { $0 }
        selectedTextIndex = nil

        if tool == .text, let point = startPoint {
            promptText(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = bounded(imagePoint(from: event))
        if let index = draggedTextIndex, let point {
            moveTextItem(at: index, to: CGPoint(x: point.x - draggedTextOffset.x, y: point.y - draggedTextOffset.y))
            return
        }

        currentPoint = point
        if tool == .pen, let point {
            currentPenPoints.append(point)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if draggedTextIndex != nil {
            draggedTextIndex = nil
            NSCursor.openHand.set()
            return
        }

        guard let start = startPoint, let end = currentPoint, tool != .text else {
            clearPreview()
            return
        }

        let rect = normalizedRect(from: start, to: end)
        switch tool {
        case .rectangle:
            items.append(.rectangle(rect, style))
        case .ellipse:
            items.append(.ellipse(rect, style))
        case .arrow:
            items.append(.arrow(start, end, style))
        case .pen:
            items.append(.pen(currentPenPoints, style))
        case .mosaic:
            items.append(.mosaic(points(in: rect, spacing: max(8, style.lineWidth * 2)), max(8, style.lineWidth * 2)))
        case .text:
            break
        }
        clearPreview()
    }

    func undo() {
        guard !items.isEmpty else { return }
        items.removeLast()
        selectedTextIndex = nil
    }

    func updateSelectedTextFontSize(_ fontSize: CGFloat) {
        guard let index = selectedTextIndex,
              items.indices.contains(index),
              case let .text(text, point, itemStyle) = items[index] else {
            style.fontSize = fontSize
            return
        }

        var updatedStyle = itemStyle
        updatedStyle.fontSize = fontSize
        items[index] = .text(text, point, updatedStyle)
    }

    func renderedPNGData() -> Data? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(imageSize.width.rounded(.up)),
            pixelsHigh: Int(imageSize.height.rounded(.up)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        let previousContext = NSGraphicsContext.current
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.clear.setFill()
        imageRect.fill()
        drawContent(in: imageRect)
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.current = previousContext

        return bitmap.representation(using: .png, properties: [:])
    }

    func releaseLargeResources() {
        items.removeAll(keepingCapacity: false)
        currentPenPoints.removeAll(keepingCapacity: false)
        onTextSelectionChanged = nil
        mosaicBitmap = nil
        image = nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    private func drawPreview() {
        guard let start = startPoint, let end = currentPoint, tool != .text else { return }
        let rect = normalizedRect(from: start, to: end)
        switch tool {
        case .rectangle:
            draw(.rectangle(rect, style))
        case .ellipse:
            draw(.ellipse(rect, style))
        case .arrow:
            draw(.arrow(start, end, style))
        case .pen:
            draw(.pen(currentPenPoints, style))
        case .mosaic:
            drawMosaic(points: points(in: rect, spacing: max(8, style.lineWidth * 2)), brushSize: max(8, style.lineWidth * 2))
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
            drawPen(points: points, style: style)
        case let .mosaic(points, brushSize):
            drawMosaic(points: points, brushSize: brushSize)
        case let .text(text, point, style):
            drawText(text, at: point, style: style)
        }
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

    private func drawPen(points: [CGPoint], style: AnnotationStyle) {
        guard points.count > 1 else { return }
        style.color.setStroke()
        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        path.lineWidth = style.lineWidth
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
    }

    private func drawMosaic(points: [CGPoint], brushSize: CGFloat) {
        guard !points.isEmpty else { return }
        let block = max(8, brushSize)
        for point in points {
            NSGraphicsContext.saveGraphicsState()
            let rect = CGRect(x: point.x - block / 2, y: point.y - block / 2, width: block, height: block)
            NSBezierPath(rect: rect).addClip()
            var y = rect.minY
            while y < rect.maxY {
                var x = rect.minX
                while x < rect.maxX {
                    let sample = mosaicColor(at: CGPoint(x: x, y: y))
                    sample.withAlphaComponent(0.95).setFill()
                    NSRect(x: x, y: y, width: block / 2, height: block / 2).fill()
                    x += block / 2
                }
                y += block / 2
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func points(in rect: CGRect, spacing: CGFloat) -> [CGPoint] {
        guard rect.width > 4, rect.height > 4 else { return [] }
        var result: [CGPoint] = []
        var y = rect.minY + spacing / 2
        while y < rect.maxY {
            var x = rect.minX + spacing / 2
            while x < rect.maxX {
                result.append(CGPoint(x: x, y: y))
                x += spacing
            }
            y += spacing
        }
        return result
    }

    private func drawMosaic(in rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        let block: CGFloat = 14
        var y = rect.minY
        while y < rect.maxY {
            var x = rect.minX
            while x < rect.maxX {
                let sample = mosaicColor(at: CGPoint(x: x, y: y))
                sample.withAlphaComponent(0.95).setFill()
                NSRect(x: x, y: y, width: block, height: block).fill()
                x += block
            }
            y += block
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func makeMosaicBitmap() -> NSBitmapImageRep? {
        guard let image else { return nil }
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage)
    }

    private func mosaicColor(at point: CGPoint) -> NSColor {
        guard let bitmap = mosaicBitmap else { return .gray }
        let xScale = CGFloat(bitmap.pixelsWide) / max(imageRect.width, 1)
        let yScale = CGFloat(bitmap.pixelsHigh) / max(imageRect.height, 1)
        let pixelX = Int(min(max(point.x * xScale, 0), CGFloat(bitmap.pixelsWide - 1)))
        let pixelY = Int(min(max((imageRect.height - point.y) * yScale, 0), CGFloat(bitmap.pixelsHigh - 1)))
        return bitmap.colorAt(x: pixelX, y: pixelY) ?? .gray
    }

    private func drawText(_ text: String, at point: CGPoint, style: AnnotationStyle) {
        text.draw(at: point, withAttributes: textAttributes(for: style))
    }

    private func promptText(at point: CGPoint) {
        let alert = NSAlert()
        alert.messageText = "输入文字"
        alert.informativeText = "请输入要添加到截图上的文字。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")

        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            items.append(.text(field.stringValue, point, style))
        }
    }

    private func textAttributes(for style: AnnotationStyle) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.boldSystemFont(ofSize: style.fontSize),
            .foregroundColor: style.color
        ]
    }

    private func textItemIndex(at point: CGPoint) -> (index: Int, origin: CGPoint)? {
        for index in items.indices.reversed() {
            guard case let .text(text, origin, style) = items[index] else { continue }
            if textRect(text, at: origin, style: style).insetBy(dx: -8, dy: -8).contains(point) {
                return (index, origin)
            }
        }
        return nil
    }

    private func moveTextItem(at index: Int, to point: CGPoint) {
        guard items.indices.contains(index),
              case let .text(text, _, style) = items[index] else { return }

        let size = text.size(withAttributes: textAttributes(for: style))
        let boundedOrigin = CGPoint(
            x: min(max(point.x, imageRect.minX), max(imageRect.minX, imageRect.maxX - size.width)),
            y: min(max(point.y, imageRect.minY), max(imageRect.minY, imageRect.maxY - size.height))
        )
        items[index] = .text(text, boundedOrigin, style)
    }

    private func notifyTextSelection() {
        guard let selectedTextIndex,
              items.indices.contains(selectedTextIndex),
              case let .text(_, _, style) = items[selectedTextIndex] else {
            onTextSelectionChanged?(nil)
            return
        }
        onTextSelectionChanged?(style)
    }

    private func textRect(_ text: String, at point: CGPoint, style: AnnotationStyle) -> CGRect {
        let size = text.size(withAttributes: textAttributes(for: style))
        return CGRect(origin: point, size: size)
    }

    private func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(start.x - end.x),
            height: abs(start.y - end.y)
        )
    }

    private func bounded(_ point: CGPoint?) -> CGPoint? {
        guard let point else { return nil }
        return CGPoint(
            x: min(max(point.x, imageRect.minX), imageRect.maxX),
            y: min(max(point.y, imageRect.minY), imageRect.maxY)
        )
    }

    private func imagePoint(from event: NSEvent) -> CGPoint {
        let viewPoint = convert(event.locationInWindow, from: nil)
        return CGPoint(x: viewPoint.x / zoomScale, y: viewPoint.y / zoomScale)
    }

    private func clearPreview() {
        startPoint = nil
        currentPoint = nil
        currentPenPoints = []
        needsDisplay = true
    }
}
