import AppKit
import CoreGraphics
import Foundation
import UserNotifications

final class ScreenshotService {
    let saveDirectory: URL
    var onCapture: ((URL) -> Void)?
    var onPermissionDenied: (() -> Void)?
    var onRecordingStateChanged: ((Bool, Bool) -> Void)?
    var onRecordingStartFailed: ((String) -> Void)?
    var onRecordingFinished: ((URL) -> Void)?

    private var selectionController: SelectionWindowController?
    private var recordingURL: URL?
    private let screenRecorder: ScreenRecorder
    private var annotationBitmap: NSBitmapImageRep?
    private var annotationImageSize: CGSize = .zero
    private var annotationSelectionRect: CGRect = .zero

    var isRecording: Bool {
        screenRecorder.isRecording
    }

    var isRecordingPaused: Bool {
        screenRecorder.isPaused
    }

    init() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        saveDirectory = desktop ?? FileManager.default.homeDirectoryForCurrentUser
        screenRecorder = ScreenRecorder(saveDirectory: saveDirectory)
        screenRecorder.onStateChanged = { [weak self] state in
            self?.onRecordingStateChanged?(state != .idle, state == .paused)
        }
        screenRecorder.onFailed = { [weak self] message in
            self?.onRecordingStartFailed?(message)
            self?.notify(title: "录屏失败", subtitle: message)
        }
        screenRecorder.onFinished = { [weak self] url in
            self?.recordingURL = nil
            self?.notify(title: "录屏完成", subtitle: url.lastPathComponent)
            self?.onRecordingFinished?(url)
        }
        try? FileManager.default.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
    }

    func captureFullScreen() {
        guard ensureScreenCaptureAccess() else { return }
        guard let screen = NSScreen.main else {
            notify(title: "截图失败", subtitle: "无法读取主屏幕")
            return
        }
        captureToFile(rect: screen.frame)
    }

    func captureSelection() {
        guard ensureScreenCaptureAccess() else { return }
        guard let screen = NSScreen.main else {
            captureFullScreen()
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let controller = SelectionWindowController(screen: screen) { [weak self] selection in
            guard let self else { return }
            self.selectionController = nil
            guard let selection else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                self.capture(selection: selection)
            }
        }
        selectionController = controller
        controller.show()
    }

    func prepareFullScreenRecording(_ completion: @escaping (CGRect?) -> Void) {
        guard ensureScreenCaptureAccess() else { return }
        guard let screen = NSScreen.main else {
            notify(title: "录屏失败", subtitle: "无法读取主屏幕")
            completion(nil)
            return
        }
        completion(screen.frame)
    }

    func prepareSelectionRecording(_ completion: @escaping (CGRect?) -> Void) {
        guard ensureScreenCaptureAccess() else { return }
        guard let screen = NSScreen.main else {
            prepareFullScreenRecording(completion)
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let controller = SelectionWindowController(screen: screen) { [weak self] selection in
            guard let self else { return }
            self.selectionController = nil
            guard let selection else {
                completion(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                let screen = selection.screen
                let selectionRect = selection.rect.integral
                guard selectionRect.width > 2, selectionRect.height > 2 else {
                    completion(nil)
                    return
                }
                let captureRect = CGRect(
                    x: screen.frame.minX + selectionRect.minX,
                    y: screen.frame.minY + selectionRect.minY,
                    width: selectionRect.width,
                    height: selectionRect.height
                )
                completion(captureRect)
            }
        }
        selectionController = controller
        controller.show()
    }

    func startRecording(rect: CGRect) {
        guard recordingURL == nil else {
            notify(title: "正在录屏", subtitle: "请先停止当前录屏")
            return
        }
        let fileURL = saveDirectory.appendingPathComponent(recordingFileName())
        recordingURL = fileURL
        screenRecorder.start(rect: rect, outputURL: fileURL)
    }

    func togglePauseRecording() {
        guard isRecording || isRecordingPaused else {
            notify(title: "没有正在录屏", subtitle: "当前没有可暂停的录屏任务")
            return
        }
        if isRecordingPaused {
            screenRecorder.resume()
        } else {
            screenRecorder.pause()
        }
    }

    func stopRecording() {
        guard isRecording || isRecordingPaused else {
            notify(title: "没有正在录屏", subtitle: "当前没有可停止的录屏任务")
            return
        }
        screenRecorder.stop()
    }

    private func capture(selection: SelectionWindowController.Selection) {
        let screen = selection.screen
        let selectionRect = selection.rect.integral
        guard selectionRect.width > 2, selectionRect.height > 2 else { return }

        let captureRect = CGRect(
            x: screen.frame.minX + selectionRect.minX,
            y: screen.frame.minY + selectionRect.minY,
            width: selectionRect.width,
            height: selectionRect.height
        )
        let destinationURL: URL?
        if selection.shouldSave {
            guard let saveURL = chooseSaveURL(defaultFileName: fileName()) else { return }
            destinationURL = saveURL
        } else {
            destinationURL = nil
        }
        captureToFile(
            rect: captureRect,
            annotations: selection.annotations,
            selectionRect: selectionRect,
            opensEditor: false,
            shouldSave: selection.shouldSave,
            destinationURL: destinationURL
        )
    }

    func hasScreenCaptureAccess() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    private func ensureScreenCaptureAccess() -> Bool {
        guard hasScreenCaptureAccess() else {
            notify(title: "需要录屏权限", subtitle: "请在系统设置中允许快截录制屏幕，然后重启快截")
            onPermissionDenied?()
            return false
        }
        return true
    }

    private func captureToFile(rect: CGRect) {
        guard rect.width > 2, rect.height > 2 else { return }
        let fileURL = saveDirectory.appendingPathComponent(fileName())
        runScreenCapture(arguments: ["-x", "-R", screenCaptureRectArgument(rect), fileURL.path], fileURL: fileURL, annotations: [], selectionRect: .zero, opensEditor: true)
    }

    private func captureToFile(rect: CGRect, annotations: [AnnotationItem], selectionRect: CGRect, opensEditor: Bool, shouldSave: Bool, destinationURL: URL? = nil) {
        guard rect.width > 2, rect.height > 2 else { return }
        let directory = shouldSave ? saveDirectory : FileManager.default.temporaryDirectory
        let fileURL = destinationURL ?? directory.appendingPathComponent(fileName())
        runScreenCapture(
            arguments: ["-x", "-R", screenCaptureRectArgument(rect), fileURL.path],
            fileURL: fileURL,
            annotations: annotations,
            selectionRect: selectionRect,
            opensEditor: opensEditor,
            shouldKeepFile: shouldSave
        )
    }

    private func chooseSaveURL(defaultFileName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.nameFieldStringValue = defaultFileName
        panel.directoryURL = saveDirectory
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedFileTypes = ["png"]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func runScreenCapture(arguments: [String], fileURL: URL, annotations: [AnnotationItem], selectionRect: CGRect, opensEditor: Bool, shouldKeepFile: Bool = true) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self else { return }
                if process.terminationStatus == 0, FileManager.default.fileExists(atPath: fileURL.path) {
                    if annotations.isEmpty {
                        self.completeCapture(fileURL, opensEditor: opensEditor, shouldKeepFile: shouldKeepFile)
                    } else if self.apply(annotations: annotations, selectionRect: selectionRect, to: fileURL) {
                        self.completeCapture(fileURL, opensEditor: opensEditor, shouldKeepFile: shouldKeepFile)
                    } else {
                        self.notify(title: "截图失败", subtitle: "无法写入标注")
                    }
                } else {
                    try? FileManager.default.removeItem(at: fileURL)
                    self.notify(title: "截图失败", subtitle: "系统截图命令没有生成图片")
                }
            }
        }

        do {
            try process.run()
        } catch {
            notify(title: "截图失败", subtitle: error.localizedDescription)
        }
    }

    private func screenCaptureRectArgument(_ rect: CGRect) -> String {
        let integral = rect.integral
        return "\(Int(integral.minX)),\(Int(integral.minY)),\(Int(integral.width)),\(Int(integral.height))"
    }

    private func fileSize(at url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private func completeCapture(_ fileURL: URL, opensEditor: Bool, shouldKeepFile: Bool = true) {
        notify(title: shouldKeepFile ? "截图已保存" : "截图已复制", subtitle: shouldKeepFile ? fileURL.lastPathComponent : "已复制到剪贴板")
        if opensEditor {
            onCapture?(fileURL)
        } else {
            copyImageToPasteboard(fileURL)
            if !shouldKeepFile {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    private func apply(annotations: [AnnotationItem], selectionRect: CGRect, to fileURL: URL) -> Bool {
        guard let image = NSImage(contentsOf: fileURL) else { return false }
        let output = NSImage(size: image.size)
        annotationImageSize = image.size
        annotationBitmap = imageBitmap(for: image)
        annotationSelectionRect = selectionRect
        output.lockFocus()
        image.draw(in: CGRect(origin: .zero, size: image.size))

        let transform = NSAffineTransform()
        transform.translateX(by: -selectionRect.minX, yBy: image.size.height + selectionRect.minY)
        transform.scaleX(by: 1, yBy: -1)
        transform.concat()

        for item in annotations {
            draw(item)
        }
        output.unlockFocus()
        annotationBitmap = nil
        annotationImageSize = .zero
        annotationSelectionRect = .zero

        guard let tiff = output.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try png.write(to: fileURL)
            return true
        } catch {
            return false
        }
    }

    private func copyImageToPasteboard(_ fileURL: URL) {
        guard let image = NSImage(contentsOf: fileURL) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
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
            text.draw(at: point, withAttributes: textAttributes(for: style))
        case let .mosaic(points, brushSize):
            drawMosaic(points: points, brushSize: brushSize)
        }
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
                    let samplePoint = CGPoint(x: min(x + block / 4, rect.maxX - 1), y: min(y + block / 4, rect.maxY - 1))
                    let color = mosaicColor(at: samplePoint)
                    color.withAlphaComponent(0.96).setFill()
                    CGRect(x: x, y: y, width: block / 2, height: block / 2).fill()
                    x += block / 2
                }
                y += block / 2
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func imageBitmap(for image: NSImage) -> NSBitmapImageRep? {
        var proposedRect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return nil
        }
        return NSBitmapImageRep(cgImage: cgImage)
    }

    private func mosaicColor(at point: CGPoint) -> NSColor {
        guard let bitmap = annotationBitmap else { return .gray }
        let scaleX = CGFloat(bitmap.pixelsWide) / max(annotationImageSize.width, 1)
        let scaleY = CGFloat(bitmap.pixelsHigh) / max(annotationImageSize.height, 1)
        let localX = point.x - annotationSelectionRect.minX
        let localY = point.y - annotationSelectionRect.minY
        let pixelX = Int(min(max(localX * scaleX, 0), CGFloat(bitmap.pixelsWide - 1)))
        let pixelY = Int(min(max(localY * scaleY, 0), CGFloat(bitmap.pixelsHigh - 1)))
        return bitmap.colorAt(x: pixelX, y: pixelY) ?? .gray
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

    private func fileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "QuickShot_\(formatter.string(from: Date())).png"
    }

    private func recordingFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "QuickShot_Record_\(formatter.string(from: Date())).mov"
    }

    private func notify(title: String, subtitle: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.sound = .default

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
