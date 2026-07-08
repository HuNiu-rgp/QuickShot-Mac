import AppKit

let app = NSApplication.shared

let arguments = CommandLine.arguments
let delegate: NSApplicationDelegate
if let editorIndex = arguments.firstIndex(of: "--editor"),
   arguments.indices.contains(editorIndex + 1) {
    let fileURL = URL(fileURLWithPath: arguments[editorIndex + 1])
    delegate = EditorAppDelegate(fileURL: fileURL)
    app.setActivationPolicy(.accessory)
} else {
    delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
}

app.delegate = delegate
app.run()
