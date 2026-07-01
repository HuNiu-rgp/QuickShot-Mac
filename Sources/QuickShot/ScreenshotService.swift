import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import UserNotifications

final class ScreenshotService {
    let saveDirectory: URL
    var onCapture: ((URL) -> Void)?
    var onPermissionDenied: (() -> Void)?

    private var selectionController: SelectionWindowController?
    private let pngContentType = UTTypeReference("public.png")!

    init() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        saveDirectory = desktop ?? FileManager.default.homeDirectoryForCurrentUser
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.capture(selection: selection)
            }
        }
        selectionController = controller
        controller.show()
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
        captureToFile(rect: captureRect)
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
        let configuration = SCScreenshotConfiguration()
        configuration.fileURL = fileURL
        configuration.contentType = pngContentType
        configuration.showsCursor = false

        SCScreenshotManager.captureScreenshot(rect: rect, configuration: configuration) { [weak self] output, error in
            autoreleasepool {
                guard let self else { return }
                if let error {
                    DispatchQueue.main.async {
                        self.notify(title: "截图失败", subtitle: error.localizedDescription)
                    }
                    return
                }

                if FileManager.default.fileExists(atPath: fileURL.path) {
                    DispatchQueue.main.async {
                        self.completeCapture(fileURL)
                    }
                } else if let image = output?.sdrImage {
                    self.save(image: image, to: fileURL)
                } else {
                    self.captureImageFallback(rect: rect, fileURL: fileURL)
                }
            }
        }
    }

    private func captureImageFallback(rect: CGRect, fileURL: URL) {
        SCScreenshotManager.captureImage(in: rect) { [weak self] image, error in
            autoreleasepool {
                guard let self else { return }
                if let image {
                    self.save(image: image, to: fileURL)
                } else {
                    DispatchQueue.main.async {
                        self.notify(title: "截图失败", subtitle: error?.localizedDescription ?? "没有生成截图文件")
                    }
                }
            }
        }
    }

    private func save(image: CGImage, to fileURL: URL) {
        guard let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, "public.png" as CFString, 1, nil) else {
            notify(title: "截图失败", subtitle: "无法创建 PNG 文件")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            DispatchQueue.main.async {
                self.notify(title: "截图失败", subtitle: "无法写入 PNG 文件")
            }
            return
        }
        DispatchQueue.main.async {
            self.completeCapture(fileURL)
        }
    }

    private func completeCapture(_ fileURL: URL) {
        notify(title: "截图完成", subtitle: fileURL.lastPathComponent)
        onCapture?(fileURL)
    }

    private func fileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "QuickShot_\(formatter.string(from: Date())).png"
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
