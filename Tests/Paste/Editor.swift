import AppKit

// A second process with a real responder chain. No system clipboard reads.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let mode = CommandLine.arguments[1]
let board = NSPasteboard(name: .init(CommandLine.arguments[2]))
let menu = NSMenu()
let edit = menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
let commands = NSMenu()
edit.submenu = commands
let paste = commands.addItem(withTitle: "Paste", action: #selector(NSTextView.paste(_:)), keyEquivalent: "v")
app.mainMenu = menu

final class Editor: NSTextView {
    override func paste(_ sender: Any?) {
        if mode == "container" {
            string = board.string(forType: .string) ?? ""
        } else {
            _ = readSelection(from: board)
        }
        exit(mode != "empty" && string == "Bloodflow paste test" ? 0 : 1)
    }
}

let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
                      styleMask: [.titled], backing: .buffered, defer: false)
window.title = "Bloodflow paste test"
let editor = Editor(frame: window.contentView!.bounds)
window.contentView = editor
window.center()
window.makeKeyAndOrderFront(nil)
if mode == "field" {
    window.makeFirstResponder(editor)
} else {
    editor.isEditable = false
    editor.isSelectable = false
    window.makeFirstResponder(nil)
    commands.autoenablesItems = false
    paste.target = editor
    paste.isEnabled = mode == "container"
}
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(mode == "empty" ? 0 : 1) }
app.run()
