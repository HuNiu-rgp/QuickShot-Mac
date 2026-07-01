import AppKit
import CoreGraphics
import Foundation
import UserNotifications

final class ScreenshotService {
    let saveDirectory: URL
    var onCapture: ((URL) -> Void)?
    var onPermissionDenied: (() -> Void)?

    private var selectionController: SelectionWindowController?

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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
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
        runScreenCapture(arguments: ["-x", "-R", screenCaptureRectArgument(rect), fileURL.path], fileURL: fileURL)
    }

    private func runScreenCapture(arguments: [String], fileURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self else { return }
                if process.terminationStatus == 0, FileManager.default.fileExists(atPath: fileURL.path) {
                    self.completeCapture(fileURL)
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
