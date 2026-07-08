import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let screenshotService = ScreenshotService()
    private var hotKeyManager: HotKeyManager?
    private var settingsWindowController: SettingsWindowController?
    private var editorProcess: Process?
    private var stopRecordingMenuItem: NSMenuItem?
    private var pauseRecordingMenuItem: NSMenuItem?
    private var recordingControlWindowController: RecordingControlWindowController?
    private var pendingRecordingRect: CGRect?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureNotifications()
        configureStatusItem()
        screenshotService.onCapture = { [weak self] url in
            self?.openEditor(for: url)
        }
        screenshotService.onPermissionDenied = { [weak self] in
            self?.openScreenCaptureSettings()
        }
        screenshotService.onRecordingStateChanged = { [weak self] _, _ in
            self?.updateRecordingMenu()
            self?.updateRecordingControl()
        }
        screenshotService.onRecordingStartFailed = { [weak self] message in
            self?.showRecordingStartError(message)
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
        menu.addItem(menuItem("全屏录屏", action: #selector(recordFullScreen), keyEquivalent: "r"))
        menu.addItem(menuItem("区域录屏", action: #selector(recordSelection), keyEquivalent: "e"))
        let pauseItem = menuItem("暂停录屏", action: #selector(togglePauseRecording), keyEquivalent: "")
        pauseRecordingMenuItem = pauseItem
        menu.addItem(pauseItem)
        let stopItem = menuItem("停止录屏", action: #selector(stopRecording), keyEquivalent: "x")
        stopRecordingMenuItem = stopItem
        menu.addItem(stopItem)
        menu.addItem(.separator())
        menu.addItem(menuItem("设置快捷键", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(menuItem("检查录屏权限", action: #selector(showPermissionStatus), keyEquivalent: "p"))
        menu.addItem(menuItem("打开保存目录", action: #selector(openSaveFolder), keyEquivalent: "o"))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出快截", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
        updateRecordingMenu()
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

    @objc private func recordFullScreen() {
        handle(.fullScreenRecording)
    }

    @objc private func recordSelection() {
        handle(.selectionRecording)
    }

    @objc private func stopRecording() {
        handle(.stopRecording)
    }

    @objc private func togglePauseRecording() {
        screenshotService.togglePauseRecording()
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
        case .fullScreenRecording:
            screenshotService.prepareFullScreenRecording { [weak self] rect in
                self?.showRecordingControl(for: rect)
            }
        case .selectionRecording:
            screenshotService.prepareSelectionRecording { [weak self] rect in
                self?.showRecordingControl(for: rect)
            }
        case .stopRecording:
            screenshotService.stopRecording()
        }
    }

    private func registerHotKeys() {
        let store = SettingsStore.shared
        hotKeyManager?.register(shortcuts: [
            .fullScreen: store.fullScreenShortcut,
            .selection: store.selectionShortcut,
            .fullScreenRecording: store.fullScreenRecordingShortcut,
            .selectionRecording: store.selectionRecordingShortcut,
            .stopRecording: store.stopRecordingShortcut
        ])
    }

    private func updateRecordingMenu() {
        stopRecordingMenuItem?.isEnabled = screenshotService.isRecording
        pauseRecordingMenuItem?.isEnabled = screenshotService.isRecording
        pauseRecordingMenuItem?.title = screenshotService.isRecordingPaused ? "继续录屏" : "暂停录屏"
    }

    private func showRecordingControl(for rect: CGRect?) {
        guard let rect else { return }
        pendingRecordingRect = rect

        if recordingControlWindowController == nil {
            let controller = RecordingControlWindowController()
            controller.onStart = { [weak self] in
                guard let self, let rect = self.pendingRecordingRect else { return }
                self.recordingControlWindowController?.markStarting()
                self.screenshotService.startRecording(rect: rect)
            }
            controller.onPauseToggle = { [weak self] in
                self?.screenshotService.togglePauseRecording()
            }
            controller.onStop = { [weak self] in
                self?.screenshotService.stopRecording()
            }
            recordingControlWindowController = controller
        }

        updateRecordingControl()
        recordingControlWindowController?.showWindow(nil)
        recordingControlWindowController?.window?.makeKeyAndOrderFront(nil)
        recordingControlWindowController?.window?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updateRecordingControl() {
        recordingControlWindowController?.update(
            isRecording: screenshotService.isRecording,
            isPaused: screenshotService.isRecordingPaused
        )
    }

    private func showRecordingStartError(_ message: String) {
        updateRecordingControl()
        let alert = NSAlert()
        alert.messageText = "录屏启动失败"
        alert.informativeText = message
        alert.addButton(withTitle: "确定")
        alert.runModal()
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
