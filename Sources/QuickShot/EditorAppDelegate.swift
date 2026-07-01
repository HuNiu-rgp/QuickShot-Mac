import AppKit

final class EditorAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let fileURL: URL
    private var annotationWindowController: AnnotationWindowController?
    private var didCleanUp = false

    init(fileURL: URL) {
        self.fileURL = fileURL
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let controller = AnnotationWindowController(fileURL: fileURL) else {
            NSApp.terminate(nil)
            return
        }

        annotationWindowController = controller
        controller.window?.delegate = self
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanUpEditor()
    }

    func windowWillClose(_ notification: Notification) {
        cleanUpEditor()
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    private func cleanUpEditor() {
        guard !didCleanUp else { return }
        didCleanUp = true
        annotationWindowController?.handleWindowWillClose()
        annotationWindowController = nil
    }
}
