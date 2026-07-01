import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let screenshotService = ScreenshotService()
    private var hotKeyManager: HotKeyManager?
    private var settingsWindowController: SettingsWindowController?
    private var editorProcess: Process?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureNotifications()
        configureStatusItem()
        screenshotService.onCapture = { [weak self] url in
            self?.openEditor(for: url)
        }
        screenshotService.onPermissionDenied = { [weak self] in
            self?.openScreenCaptureSettings()
        }

        hotKeyManager = HotKeyManager { [weak self] action in
            self?.handle(action)
        }
        registerHotKeys()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregisterAll()
    }

    private func configureNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func configureStatusItem() {
        if let logo = NSImage(named: "logo-source") {
            logo.size = NSSize(width: 18, height: 18)
            NSApp.applicationIconImage = logo
            statusItem.button?.image = logo
        } else {
            statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "快截")
        }
        statusItem.button?.imagePosition = .imageOnly

        let menu = NSMenu()
        menu.addItem(menuItem("全屏截图", action: #selector(captureFullScreen), keyEquivalent: "s"))
        menu.addItem(menuItem("区域截图", action: #selector(captureSelection), keyEquivalent: "a"))
        menu.addItem(.separator())
        menu.addItem(menuItem("设置快捷键", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(menuItem("检查录屏权限", action: #selector(showPermissionStatus), keyEquivalent: "p"))
        menu.addItem(menuItem("打开保存目录", action: #selector(openSaveFolder), keyEquivalent: "o"))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出快截", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func menuItem(_ title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.keyEquivalentModifierMask = [.command]
        return item
    }

    @objc private func captureFullScreen() {
        handle(.fullScreen)
    }

    @objc private func captureSelection() {
        handle(.selection)
    }

    @objc private func openSaveFolder() {
        NSWorkspace.shared.open(screenshotService.saveDirectory)
    }

    @objc private func openSettings() {
        if settingsWindowController == nil {
            let controller = SettingsWindowController()
            controller.onShortcutsChanged = { [weak self] in
                self?.registerHotKeys()
            }
            controller.window?.delegate = self
            settingsWindowController = controller
        }
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showPermissionStatus() {
        let bundle = Bundle.main
        let bundleID = bundle.bundleIdentifier ?? "未知"
        let path = bundle.bundlePath
        let status = screenshotService.hasScreenCaptureAccess() ? "已授权" : "未授权或需要重启应用"

        let alert = NSAlert()
        alert.messageText = "录屏权限状态：\(status)"
        alert.informativeText = "Bundle ID: \(bundleID)\n路径: \(path)\n\n如果系统设置里已打开权限，但这里仍显示未授权，请完全退出快截后重新打开。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenCaptureSettings()
        }
    }

    private func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func handle(_ action: HotKeyAction) {
        switch action {
        case .fullScreen:
            screenshotService.captureFullScreen()
        case .selection:
            screenshotService.captureSelection()
        }
    }

    private func registerHotKeys() {
        let store = SettingsStore.shared
        hotKeyManager?.register(shortcuts: [
            .fullScreen: store.fullScreenShortcut,
            .selection: store.selectionShortcut
        ])
    }

    private func openEditor(for url: URL) {
        if editorProcess?.isRunning == true {
            editorProcess?.terminate()
        }

        guard let executableURL = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--editor", url.path]
        process.terminationHandler = { [weak self, weak process] _ in
            DispatchQueue.main.async {
                if self?.editorProcess === process {
                    self?.editorProcess = nil
                }
            }
        }

        do {
            try process.run()
            editorProcess = process
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "无法打开标注窗口"
            alert.runModal()
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if settingsWindowController?.window === window {
            settingsWindowController = nil
        }
    }
}
