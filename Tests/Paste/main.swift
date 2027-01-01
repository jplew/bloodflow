import AppKit

guard AXIsProcessTrusted() else { print("Test host requires Accessibility"); exit(1) }
for mode in ["field", "container", "empty"] {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let editor = Process()
    editor.executableURL = URL(fileURLWithPath: ".build/PasteEditor")
    editor.arguments = [mode, board.name.rawValue]
    try editor.run()
    Thread.sleep(forTimeInterval: 0.65)
    guard let target = Destination(),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == editor.processIdentifier else {
        print("Test window not focused. Skipping paste.")
        exit(1)
    }
    let result = Destination.deliver("Bloodflow paste test", to: target, board: board)
    editor.waitUntilExit()
    guard editor.terminationStatus == 0, result == (mode == "empty" ? .copied : .pasteSent),
          board.string(forType: .string) == "Bloodflow paste test" else {
        print("Failed paste check", mode, result)
        exit(1)
    }
    print("Passed paste check", mode, result)
}
